import Foundation

/// A dismissed consent dialog may briefly report progress and then disappear.
/// Keep the local package available until iOS has actually received it.
struct InstallationObservation {
    private var started = false
    private var endedSamples = 0
    mutating func completed(raw: Double?, payloadDelivered: Bool) -> Bool {
        if let raw, raw.isFinite, raw > 0 {
            started = true; endedSamples = 0
        } else if started && payloadDelivered {
            endedSamples += 1
        } else { endedSamples = 0 }
        return started && payloadDelivered && endedSamples >= 3
    }
}

/// iOS may read an IPA in ranges; a successful prefix request is not delivery.
struct InstallPayloadCoverage {
    private var ranges: [Range<Int64>] = []
    mutating func record(size: Int64, rangeHeader: String?) -> Bool {
        guard size > 0 else { return false }
        var start: Int64 = 0; var end = size
        if let header = rangeHeader {
            guard header.hasPrefix("bytes="), !header.contains(",") else { return false }
            let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return false }
            if parts[0].isEmpty {
                guard let suffix = Int64(parts[1]), suffix > 0 else { return false }
                start = max(0, size - min(size, suffix))
            } else {
                guard let first = Int64(parts[0]), first >= 0, first < size else { return false }
                start = first
                if !parts[1].isEmpty {
                    guard let last = Int64(parts[1]), last >= first else { return false }
                    end = min(last, size - 1) + 1
                }
            }
        }
        ranges.append(start..<end)
        var merged: [Range<Int64>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges = merged
        return ranges.count == 1 && ranges[0] == (0..<size)
    }
}

struct InstallAuthorization: Sendable {
    let accessID: String
    let credential: String
    let installationID: String
}
struct InstallManifest: Decodable, Sendable {
    let id: String
    let expires_at: Double
    let manifest_url: URL
    let page_url: URL
    var installationURL: URL? {
        guard let encoded = manifest_url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "itms-services://?action=download-manifest&url=" + encoded)
    }
}
enum InstallManifestError: LocalizedError {
    case unavailable, invalidResponse, expired, busy, timeout
    var errorDescription: String? {
        switch self {
        case .unavailable: "Не удалось связаться с сервером установки. Проверьте интернет и попробуйте ещё раз."
        case .invalidResponse: "Не удалось подготовить установку. Попробуйте ещё раз."
        case .expired: "Срок запроса установки закончился. Нажмите «Установить» ещё раз."
        case .busy: "Установка пока недоступна. Подождите несколько секунд и попробуйте ещё раз."
        case .timeout: "iPhone не завершил установку. Проверьте свободное место и повторите попытку."
        }
    }
}
private final class ManifestSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
actor InstallManifestClient {
    static let endpoint = URL(string: "https://dzhabaapps.ru/api/install-manifest")!
    private let endpoint: URL
    private let session: URLSession
    init(endpoint: URL = InstallManifestClient.endpoint, session: URLSession? = nil) {
        self.endpoint = endpoint
        if let session { self.session = session }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: config)
        }
    }
    func prepare(id: UUID, port: Int, bundleID: String, version: String, title: String,
                 authorization: InstallAuthorization) async throws -> InstallManifest {
        guard (4000...8000).contains(port), !bundleID.isEmpty else { throw InstallManifestError.invalidResponse }
        var request = URLRequest(url: endpoint.appendingPathComponent("jobs"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer " + authorization.credential, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["id": id.uuidString, "port": port,
            "bundle": bundleID, "version": version, "title": title,
            "access_id": authorization.accessID, "installation_id": authorization.installationID])
        for attempt in 0..<3 {
            try Task.checkCancellation()
            let data: Data
            let response: URLResponse
            do { (data, response) = try await session.data(for: request, delegate: ManifestSessionDelegate()) }
            catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if attempt < 2 { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000); continue }
                throw InstallManifestError.unavailable
            }
            guard let http = response as? HTTPURLResponse, data.count <= 8192 else { throw InstallManifestError.invalidResponse }
            if [429,503].contains(http.statusCode), attempt < 2 {
                try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                continue
            }
            guard http.statusCode == 200 else {
                if [401,403,410].contains(http.statusCode) { throw InstallManifestError.expired }
                if [429,503].contains(http.statusCode) { throw InstallManifestError.busy }
                throw InstallManifestError.unavailable
            }
            let result = try JSONDecoder().decode(InstallManifest.self, from: data)
            let now = Date().timeIntervalSince1970
            guard result.id.uppercased() == id.uuidString,
                  result.expires_at > now, result.expires_at <= now + 1805,
                  valid(result.manifest_url, suffix: "/manifest.plist"), valid(result.page_url, suffix: "/install"),
                  result.manifest_url.deletingLastPathComponent() == result.page_url.deletingLastPathComponent(),
                  result.installationURL != nil else { throw InstallManifestError.invalidResponse }
            return result
        }
        throw InstallManifestError.busy
    }
    private func valid(_ url: URL, suffix: String) -> Bool {
        url.scheme == "https" && url.host == endpoint.host && url.port == endpoint.port &&
        url.user == nil && url.password == nil && url.query == nil && url.fragment == nil &&
        url.path.hasPrefix(endpoint.path + "/") && url.path.hasSuffix(suffix)
    }
}

/// Only predefined categories are exposed. Never include a URL, path, token or raw error.
enum StoreIssue: String {
    case preparation = "DR-101", connection = "DR-102", response = "DR-103"
    case expired = "DR-104", busy = "DR-105", timeout = "DR-106"
    case space = "DR-107", download = "DR-201", signing = "DR-301"

    static func classify(_ error: Error) -> Self {
        if let failure = error as? InstallManifestError {
            switch failure {
            case .unavailable: return .connection
            case .invalidResponse: return .response
            case .expired: return .expired
            case .busy: return .busy
            case .timeout: return .timeout
            }
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return .space }
        if ns.domain == NSURLErrorDomain { return .connection }
        return .preparation
    }
}
