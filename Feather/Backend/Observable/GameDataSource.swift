import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum GameDataSource {
    static let blockSize: Int64 = 256 * 1024 * 1024

    static func byteCount(_ bytes: Int64) -> String {
        let gigabytes = bytes >= 1_000_000_000
        let value = Double(max(0, bytes)) / (gigabytes ? 1_000_000_000 : 1_000_000)
        let number = value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "ru_RU")))
        return "\(number) \(gigabytes ? "ГБ" : "МБ")"
    }

    static func progressText(received: Int64, total: Int64) -> String {
        guard total > 0 else { return byteCount(received) }
        return "\(byteCount(min(received, total))) из \(byteCount(total))"
    }

    struct Metadata: Decodable {
        let type: String
        let name: String
        let size: Int64?
        let file: URL?
        var sha256: String? = nil
    }

    private struct DownloadLink: Decodable {
        let href: URL
    }

    static func accepts(_ url: URL) -> Bool {
        secure(url) && ["disk.yandex.ru", "yadi.sk"].contains(url.host?.lowercased() ?? "")
            && url.path.hasPrefix("/d/") && url.pathComponents.count == 3
    }

    private static func secure(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
    }

    static func acceptsDownload(_ url: URL?) -> Bool {
        guard let url, secure(url), let host = url.host?.lowercased() else { return false }
        return host.hasSuffix(".storage.yandex.net") || host.hasSuffix(".disk.yandex.ru")
            || host.hasSuffix(".disk.yandex.net")
    }

    static func safeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    static func resolve(_ url: URL) async throws -> (Metadata, URL) {
        guard accepts(url) else { throw URLError(.unsupportedURL) }
        let metadata = try await fetch(Metadata.self, share: url, endpoint: "")
        guard metadata.type == "file" else { throw Failure.folder }
        guard let size = metadata.size, size > 0, safeName(metadata.name) else { throw Failure.changed }
        if let file = metadata.file, acceptsDownload(file) { return (metadata, file) }
        let link = try await fetch(DownloadLink.self, share: url, endpoint: "/download")
        guard acceptsDownload(link.href) else { throw URLError(.badServerResponse) }
        return (metadata, link.href)
    }

    private static func fetch<T: Decodable>(_ type: T.Type, share: URL, endpoint: String) async throws -> T {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "cloud-api.yandex.net"
        components.path = "/v1/disk/public/resources" + endpoint
        components.queryItems = [URLQueryItem(name: "public_key", value: share.absoluteString)]
        guard let url = components.url else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.url?.host == components.host else { throw URLError(.badServerResponse) }
        if http.statusCode == 429 { throw Failure.rateLimited }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(type, from: data)
    }

    static func range(from offset: Int64, size: Int64) -> ClosedRange<Int64>? {
        guard offset >= 0, offset < size else { return nil }
        return offset...(offset + min(blockSize, size - offset) - 1)
    }

    static func checkedETag(_ response: HTTPURLResponse, range: ClosedRange<Int64>, size: Int64,
                            previous: String?) throws -> String {
        if response.statusCode == 412 { throw Failure.changed }
        let expected = "bytes \(range.lowerBound)-\(range.upperBound)/\(size)"
        guard response.statusCode == 206,
              response.value(forHTTPHeaderField: "Content-Range") == expected,
              let etag = response.value(forHTTPHeaderField: "ETag"), let identity = tagIdentity(etag) else {
            throw URLError(.badServerResponse)
        }
        guard previous == nil || previous.flatMap(tagIdentity) == identity else { throw Failure.changed }
        return etag
    }

    private static func tagIdentity(_ tag: String) -> String? {
        if tag.count > 2, tag.hasPrefix("\""), tag.hasSuffix("\"") {
            return String(tag.dropFirst().dropLast())
        }
        // Yandex's storage returns an unquoted hexadecimal object identifier.
        guard tag.count == 32, tag.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return tag
    }

    enum Failure: LocalizedError {
        case folder, changed, rateLimited, corrupt, noSpace

        var errorDescription: String? {
            switch self {
            case .corrupt: return "Проверка файла не пройдена. Скачай его заново."
            case .noSpace: return "Недостаточно места на iPhone. Освободи место и повтори загрузку."
            case .folder: return "Для загрузки нужна ссылка на один файл, например ZIP."
            case .changed: return "Файл изменился. Удали старую загрузку и начни заново."
            case .rateLimited: return "Яндекс Диск временно ограничил выдачу ссылок. Попробуй чуть позже."
            }
        }
    }
}

extension GameDataSource {
    static func managed(_ url: URL) -> Bool {
        guard secure(url), url.query == nil, url.fragment == nil,
              let host = url.host?.lowercased() else { return false }
        let path = url.pathComponents
        if host == "files.dzhabaapps.ru" { return path.count > 2 }
        return host == "s3.ru1.storage.beget.cloud" && path.count >= 5 &&
            path[1] == "49dc4dd82f2c-drstorefiles" && path[2] == "public"
    }

    static func direct(_ url: URL) -> Bool {
        managed(url) && url.pathExtension.lowercased() == "zip" && safeName(url.lastPathComponent)
    }

    static func digest(_ url: URL) -> String? {
        guard managed(url) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        return stem.utf8.count == 64 && stem.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        } ? stem : nil
    }

    static func verify(_ file: URL, expected: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1024 * 1024), !part.isEmpty {
            try Task.checkCancellation()
            hash.update(data: part)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else { throw Failure.corrupt }
    }

    static func hasRoom(_ bytes: Int64) -> Bool {
        guard bytes > 0, let available = try? URL.applicationSupportDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        else { return true }
        return bytes <= available - 64 * 1024 * 1024
    }
}

struct TransferRate {
    private var sample: (time: Double, bytes: Int64)?
    private var mean: Double = 0

    private var settlingUntil: Double = 0

    mutating func foreground(now: Double = ProcessInfo.processInfo.systemUptime) {
        sample = nil
        mean = 0
        settlingUntil = now + 1.5
    }

    mutating func update(_ bytes: Int64, total: Int64, now: Double = ProcessInfo.processInfo.systemUptime) -> String? {
        guard now >= settlingUntil else { return "" }
        guard let last = sample, bytes >= last.bytes, now >= last.time, now - last.time < 5 else {
            sample = (now, bytes)
            mean = 0
            return ""
        }
        let elapsed = now - last.time
        guard elapsed >= 1 else { return nil }
        sample = (now, bytes)
        let speed = Double(bytes - last.bytes) / elapsed
        mean = mean > 0 ? 0.7 * mean + 0.3 * speed : speed
        guard mean >= 1 else { return "" }
        let rate = mean < 1_000_000 ? "\(max(1, Int(mean / 1000))) КБ/с" : GameDataSource.byteCount(Int64(mean)) + "/с"
        guard total > bytes else { return rate }
        let seconds = Int(min(604800, ceil(Double(total - bytes) / mean)))
        let eta = seconds < 60 ? "\(seconds) с" : seconds < 3600 ? "\((seconds + 59) / 60) мин" : "\(seconds / 3600) ч \(seconds / 60 % 60) мин"
        return "\(rate) · осталось ≈ \(eta)"
    }
}
