import Foundation
import Combine
import UIKit

/// One background transfer per file. Old range checkpoints remain readable.
/// The assembled file and its identity survive a relaunch. State and delegate callbacks run on the main queue.
final class GameDataDownload: NSObject, ObservableObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = GameDataDownload()
    static let sessionID = (Bundle.main.bundleIdentifier ?? "Feather") + ".game-data"

    struct Transfer: Codable {
        let id: UUID
        let share: URL
        let size: Int64
        let name: String
        var etag: String?
        var digest: String?
        var verified: Bool?
        var pausedAt: Int64?
        var title: String?
    }

    private struct Block: Codable {
        let id: UUID
        let range: ClosedRange<Int64>
        var whole: Bool?
    }

    @Published private(set) var transfer: Transfer?
    @Published private(set) var received: Int64 = 0
    @Published private(set) var working = false
    @Published private(set) var installing = false
    @Published private(set) var extractionProgress: Double?
    @Published private(set) var preparedFolder: URL?
    @Published private(set) var error: String?

    @Published private(set) var details = ""
    @Published private(set) var verifying = false
    private var speed = TransferRate()
    private var backgroundStart: (UUID, Int64)?
    @Published private(set) var backgroundGain: Int64 = 0

    func enteredBackground() {
        backgroundGain = 0
        if let transfer, working, !savingPause {
            backgroundStart = (transfer.id, received)
        } else {
            backgroundStart = nil
        }
    }

    func returnedToApp() {
        let start = backgroundStart
        backgroundStart = nil
        guard let record = transfer else { return }
        if working, !savingPause {
            speed.foreground()
            details = ""
            if let task, let marker = block(task), marker.id == record.id {
                received = max(received, min(record.size, marker.range.lowerBound + max(0, task.countOfBytesReceived)))
            }
        }
        if let (id, before) = start, id == record.id {
            backgroundGain = max(0, received - before)
        }
    }
    private var verification: Task<Void, Never>?
    private var resumeFile: URL { root.appendingPathComponent("resume.bin") }
    private var attemptedResume = false
    private var savingPause = false
    private let files = FileManager.default
    private let root = URL.applicationSupportDirectory.appendingPathComponent("DRStoreGameData", isDirectory: true)
    private var recordURL: URL { root.appendingPathComponent("transfer.json") }
    private var task: URLSessionDownloadTask?
    private var resolution: Task<Void, Never>?
    private var directURL: URL?
    private var refreshedExpiredLink = false
    private var systemCompletion: (() -> Void)?
    private var eventsFinished = false

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    private override init() {
        super.init()
        guard let data = try? Data(contentsOf: recordURL),
              let saved = try? JSONDecoder().decode(Transfer.self, from: data),
              GameDataSource.safeName(saved.name), (GameDataSource.accepts(saved.share) || GameDataSource.direct(saved.share)), saved.size > 0 else { return }
        transfer = saved
        received = length(of: payload(saved))
        if received == saved.size {
            if saved.digest != nil && saved.verified != true { verify(saved) }
            else { preparedFolder = findPreparedFolder(for: saved) }
            return
        }
        working = true
        session.getAllTasks { [weak self] tasks in
            DispatchQueue.main.async {
                guard let self, self.working, self.transfer?.id == saved.id, self.task == nil,
                      self.resolution == nil else { return }
                self.task = tasks.compactMap { $0 as? URLSessionDownloadTask }.first {
                    ($0.state == .running || $0.state == .suspended) && self.block($0)?.id == saved.id
                }
                if self.task == nil {
                    self.working = false
                    self.received = saved.pausedAt ?? self.length(of: self.payload(saved))
                    return
                }
                if self.task?.state == .suspended { self.task?.resume() }
                if let task = self.task, let block = self.block(task) {
                    self.received = block.range.lowerBound + min(max(0, task.countOfBytesReceived),
                        block.range.upperBound - block.range.lowerBound + 1)
                }
            }
        }
    }

    var ready: Bool {
        guard let transfer else { return false }
        return !working && !verifying && received == transfer.size && transfer.etag != nil && (transfer.digest == nil || transfer.verified == true)
    }

    var exportURL: URL? {
        guard ready, let transfer, length(of: payload(transfer)) == transfer.size else { return nil }
        return payload(transfer)
    }

    func start(share: URL, size: Int64 = 0, title: String? = nil) {
        guard !working, !ready, !verifying, !savingPause, GameDataSource.accepts(share) || GameDataSource.direct(share) else { return }
        if let transfer, transfer.share != share {
            error = "Сначала удали прежнюю загрузку."
            return
        }
        backgroundGain = 0
        directURL = nil
        refreshedExpiredLink = false
        speed = TransferRate()
        details = ""
        if let transfer, let data = try? Data(contentsOf: resumeFile), !data.isEmpty {
            working = true
            error = nil
            attemptedResume = true
            launch(session.downloadTask(withResumeData: data), record: transfer)
        } else {
            resolve(share: share, declared: size, title: title)
        }
    }

    func discard() {
        guard !installing else { return }
        verification?.cancel()
        verification = nil
        verifying = false
        resolution?.cancel()
        resolution = nil
        task?.cancel()
        task = nil
        savingPause = false
        working = false
        details = ""
        completeSystemEvents()
        do {
            if files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
            transfer = nil
            received = 0
            preparedFolder = nil
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func pause() {
        guard !savingPause, !verifying else { return }
        if let current = task, block(current)?.whole == true, let record = transfer {
            savingPause = true
            details = "Сохраняем прогресс…"
            task = nil
            current.cancel(byProducingResumeData: { [weak self] data in
                DispatchQueue.main.async {
                    guard let self, self.savingPause, self.transfer?.id == record.id else { return }
                    self.savingPause = false
                    self.saveResume(data, record: record)
                    self.completeSystemEvents()
                }
            })
            return
        }
        resolution?.cancel()
        resolution = nil
        task?.cancel()
        task = nil
        directURL = nil
        working = false
        if let transfer { received = length(of: payload(transfer)) }
        completeSystemEvents()
    }

    @MainActor
    func prepareFolder() async throws -> URL {
        guard !installing, let source = exportURL, let transfer else {
            throw GameArchive.Failure.destinationUnavailable
        }
        if let prepared = findPreparedFolder(for: transfer) {
            preparedFolder = prepared
            return prepared
        }
        preparedFolder = nil
        let id = transfer.id
        let directory = exportDirectory(for: transfer)
        installing = true
        extractionProgress = nil
        defer { installing = false; extractionProgress = nil }
        do {
            let folder = try await Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                return try GameArchive.install(source, in: directory, replacing: false, transferID: id) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.installing, self.transfer?.id == id else { return }
                        self.extractionProgress = max(self.extractionProgress ?? 0, fraction)
                    }
                }
            }.value
            preparedFolder = folder
            return folder
        } catch {
            throw GameArchive.writeFailure(error)
        }
    }

    func completeExport(of source: URL) {
        guard source == preparedFolder || source == exportURL || source == transfer.map(payload) else { return }
        discard()
    }

    private func exportDirectory(for record: Transfer) -> URL {
        payload(record).deletingLastPathComponent().appendingPathComponent(".export", isDirectory: true)
    }

    private func findPreparedFolder(for record: Transfer) -> URL? {
        guard let entries = try? files.contentsOfDirectory(at: exportDirectory(for: record),
            includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]),
              entries.count == 1, let folder = entries.first,
              (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return folder
    }

    func handleSystemEvents(_ completion: @escaping () -> Void) {
        systemCompletion = completion
        _ = session
        completeSystemEvents()
    }

    private func saveResume(_ data: Data?, record: Transfer) {
        working = false
        details = ""
        attemptedResume = false
        try? files.removeItem(at: resumeFile)
        var saved = record
        if let data, !data.isEmpty, (try? data.write(to: resumeFile, options: .atomic)) != nil {
            saved.pausedAt = received
        } else {
            received = 0
            saved.pausedAt = nil
            error = "Не удалось сохранить часть файла. Следующая загрузка начнётся заново."
        }
        try? persist(saved)
    }

    private func resolve(share: URL, declared: Int64 = 0, title: String? = nil) {
        working = true
        error = nil
        resolution = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    resolution = nil
                    completeSystemEvents()
                }
            }
            do {
                let metadata: GameDataSource.Metadata
                let url: URL
                if GameDataSource.direct(share) {
                    let bytes = transfer?.size ?? declared
                    guard bytes > 0 else { throw GameDataSource.Failure.changed }
                    url = share
                    metadata = .init(type: "file", name: share.lastPathComponent, size: bytes,
                                     file: share, sha256: GameDataSource.digest(share))
                } else {
                    (metadata, url) = try await GameDataSource.resolve(share)
                }
                try Task.checkCancellation()
                guard let size = metadata.size else { throw GameDataSource.Failure.changed }
                if let transfer {
                    guard transfer.name == metadata.name, transfer.size == size, transfer.digest == nil || transfer.digest == metadata.sha256 else { throw GameDataSource.Failure.changed }
                } else {
                    var directory = root
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try directory.setResourceValues(values)
                    try persist(Transfer(id: UUID(), share: share, size: size, name: metadata.name, digest: metadata.sha256, title: title))
                }
                directURL = url
                guard let record = transfer else { return }
                let offset = length(of: payload(record))
                guard GameDataSource.hasRoom(size - offset) else { throw GameDataSource.Failure.noSpace }
                if offset > 0 {
                    try enqueueBlock()
                } else {
                    received = 0
                    attemptedResume = false
                    launch(session.downloadTask(with: url), record: record)
                }
            } catch {
                if !Task.isCancelled { stop(error) }
            }
        }
    }

    private func launch(_ next: URLSessionDownloadTask, record: Transfer) {
        let marker = Block(id: record.id, range: 0...(record.size - 1), whole: true)
        next.taskDescription = (try? JSONEncoder().encode(marker)).map { String(decoding: $0, as: UTF8.self) }
        task = next
        next.resume()
    }

    private func verify(_ record: Transfer) {
        guard let digest = record.digest else { return }
        verifying = true
        let url = payload(record)
        verification = Task { @MainActor in
            let check = Task.detached(priority: .utility) { try GameDataSource.verify(url, expected: digest) }
            do {
                try await withTaskCancellationHandler(operation: { try await check.value }, onCancel: { check.cancel() })
                guard !Task.isCancelled, transfer?.id == record.id else { return }
                var verified = record
                verified.verified = true
                try persist(verified)
                preparedFolder = findPreparedFolder(for: verified)
            } catch {
                guard !Task.isCancelled, transfer?.id == record.id else { return }
                try? files.removeItem(at: url)
                stop(error)
            }
            verifying = false
            verification = nil
        }
    }

    private func enqueueBlock() throws {
        guard let transfer, let directURL,
              let range = GameDataSource.range(from: length(of: payload(transfer)), size: transfer.size) else {
            throw URLError(.badServerResponse)
        }
        var request = URLRequest(url: directURL)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.setValue(transfer.etag, forHTTPHeaderField: "If-Match")
        let description = try JSONEncoder().encode(Block(id: transfer.id, range: range))
        let next = session.downloadTask(with: request)
        next.taskDescription = String(decoding: description, as: UTF8.self)
        task = next
        next.resume()
    }

    private func persist(_ record: Transfer) throws {
        try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
        transfer = record
    }

    private func payload(_ record: Transfer) -> URL {
        root.appendingPathComponent(record.id.uuidString, isDirectory: true).appendingPathComponent(record.name)
    }

    private func length(of url: URL) -> Int64 {
        (try? files.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func block(_ task: URLSessionTask) -> Block? {
        guard let description = task.taskDescription else { return nil }
        return try? JSONDecoder().decode(Block.self, from: Data(description.utf8))
    }

    private func append(_ block: URL, to destination: URL) throws {
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: destination.path) {
            try files.moveItem(at: block, to: destination)
            return
        }
        let input = try FileHandle(forReadingFrom: block)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()
        while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try output.write(contentsOf: bytes)
        }
        try output.synchronize()
    }

    private func stop(_ failure: Error) {
        task = nil
        working = false
        if let transfer { received = length(of: payload(transfer)) }
        error = (failure as? GameDataSource.Failure)?.localizedDescription
            ?? "Загрузка прервалась. Проверь интернет и свободное место, затем нажми «Продолжить»."
    }

    private func completeSystemEvents() {
        guard eventsFinished, resolution == nil, let completion = systemCompletion else { return }
        eventsFinished = false
        systemCompletion = nil
        completion()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        eventsFinished = true
        completeSystemEvents()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard !savingPause, let range = block(downloadTask), range.id == transfer?.id, working,
              task == nil || task === downloadTask else { return }
        received = range.range.lowerBound + min(totalBytesWritten, range.range.upperBound - range.range.lowerBound + 1)
        if let value = speed.update(received, total: transfer?.size ?? 0) { details = value }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !savingPause, working, var record = transfer, let block = block(downloadTask), block.id == record.id,
              task?.taskIdentifier == downloadTask.taskIdentifier || (task == nil && resolution == nil) else { return }
        do {
            let destination = payload(record)
            guard length(of: destination) == block.range.lowerBound,
                  let response = downloadTask.response as? HTTPURLResponse,
                  (GameDataSource.direct(record.share) ? response.url == record.share : GameDataSource.acceptsDownload(response.url)) else { throw URLError(.badServerResponse) }
            task = nil
            if !GameDataSource.direct(record.share), [401, 403, 410].contains(response.statusCode), !refreshedExpiredLink {
                refreshedExpiredLink = true
                received = length(of: destination)
                try? files.removeItem(at: resumeFile)
                resolve(share: record.share)
                return
            }
            if block.whole == true {
                guard [200, 206].contains(response.statusCode), length(of: location) == record.size else {
                    throw GameDataSource.Failure.changed
                }
                record.etag = response.value(forHTTPHeaderField: "ETag") ?? "complete"
                record.pausedAt = nil
                try persist(record)
                try append(location, to: destination)
                try? files.removeItem(at: resumeFile)
                received = record.size
                working = false
                details = ""
                verify(record)
                return
            }
            let tag = try GameDataSource.checkedETag(response, range: block.range, size: record.size, previous: record.etag)
            guard length(of: location) == block.range.upperBound - block.range.lowerBound + 1 else {
                throw URLError(.badServerResponse)
            }
            if record.etag == nil {
                record.etag = tag
                try persist(record)
            }
            try append(location, to: destination)
            received = length(of: destination)
            refreshedExpiredLink = false
            if received == record.size {
                working = false
                directURL = nil
            } else if directURL == nil {
                resolve(share: record.share)
            } else {
                try enqueueBlock()
            }
        } catch {
            stop(error)
        }
    }

    func urlSession(_ session: URLSession, task completed: URLSessionTask, didCompleteWithError error: Error?) {
        guard !savingPause, working, let error, let block = block(completed), block.id == transfer?.id,
              task?.taskIdentifier == completed.taskIdentifier || (task == nil && resolution == nil) else { return }
        if block.whole == true, let record = transfer {
            task = nil
            if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                saveResume(data, record: record)
                if self.error == nil {
                    self.error = "Соединение прервалось. Нажми «Продолжить»."
                }
                return
            }
            try? files.removeItem(at: resumeFile)
            if attemptedResume {
                attemptedResume = false
                resolve(share: record.share)
                return
            }
        }
        stop(error)
    }
}
