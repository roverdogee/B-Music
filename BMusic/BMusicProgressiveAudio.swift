import Foundation

struct BMusicHTTPPlaybackError: LocalizedError, CustomNSError {
    let status: Int
    static var errorDomain: String { "com.bmusic.playback.http" }
    var errorCode: Int { status }
    var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: errorDescription ?? ""] }
    var errorDescription: String? { "音频请求失败（HTTP \(status)）。" }
}

private enum BMusicProgressiveTemporaryFiles {
    static let lock = NSLock()
    static var paths: Set<String> = []

    static func add(_ path: String) { lock.lock(); paths.insert(path); lock.unlock() }
    static func remove(_ path: String) { lock.lock(); paths.remove(path); lock.unlock() }
    static func contains(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return paths.contains(path)
    }
}

enum BMusicPlaybackDownloadPolicy {
    static let shortAudioLimit: Double = 360
    static let initialBufferDuration: Double = 30

    static func shouldStream(duration: Double) -> Bool {
        duration.isFinite && duration > shortAudioLimit
    }

    static func seconds(from text: String) -> Double {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return 0 }
        var result: Double = 0
        for part in parts {
            guard let value = Double(part), value.isFinite, value >= 0 else { return 0 }
            result = result * 60 + value
        }
        return result
    }
}

// One sparse file per song; the stream, seeks and full-cache writer share block requests.
actor BMusicProgressiveResource {
    static let blockSize = 256 * 1024
    nonisolated let fileURL: URL
    nonisolated let mediaPath: String
    private var sourceURL: URL
    private var headers: [String: String]
    private let session: URLSession
    private let file: FileHandle
    private var byteCount = 0
    private var blocks: Set<Int> = []
    private var pending: [Int: Task<Data, Error>] = [:]
    private var canceled = false

    init(url: URL, headers: [String: String], session: URLSession = .shared) throws {
        sourceURL = url
        mediaPath = url.path
        self.headers = headers
        self.session = session
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bmusic-stream-\(UUID().uuidString).m4a")
        guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        file = try FileHandle(forUpdating: fileURL)
        BMusicProgressiveTemporaryFiles.add(fileURL.path)
    }

    nonisolated static func isActiveTemporaryFile(_ url: URL) -> Bool {
        BMusicProgressiveTemporaryFiles.contains(url.path)
    }

    func updateRequest(url: URL, headers: [String: String]) {
        sourceURL = url
        self.headers = headers
    }

    func length() async throws -> Int {
        if byteCount == 0 { _ = try await block(0) }
        return byteCount
    }

    func block(_ index: Int) async throws -> Data {
        guard !canceled, index >= 0 else { throw CancellationError() }
        if blocks.contains(index) { return try readBlock(index) }
        if let task = pending[index] { return try await task.value }
        let task = Task { try await self.fetchBlock(index) }
        pending[index] = task
        defer { pending[index] = nil }
        return try await task.value
    }

    func completeFile() async throws -> URL {
        let total = try await length()
        for index in 0..<((total + Self.blockSize - 1) / Self.blockSize) {
            try Task.checkCancellation()
            _ = try await block(index)
        }
        try Task.checkCancellation()
        guard !canceled else { throw CancellationError() }
        try file.synchronize()
        return fileURL
    }

    var isComplete: Bool {
        byteCount > 0 && blocks.count == (byteCount + Self.blockSize - 1) / Self.blockSize
    }

    func cancel() {
        canceled = true
        for task in pending.values { task.cancel() }
        pending.removeAll()
    }

    private func readBlock(_ index: Int) throws -> Data {
        try file.seek(toOffset: UInt64(index * Self.blockSize))
        return try file.read(upToCount: min(Self.blockSize, byteCount - index * Self.blockSize)) ?? Data()
    }

    private func store(_ data: Data, index: Int) throws {
        try file.seek(toOffset: UInt64(index * Self.blockSize))
        try file.write(contentsOf: data)
        blocks.insert(index)
    }

    private func fetchBlock(_ index: Int) async throws -> Data {
        let start = index * Self.blockSize
        var request = URLRequest(url: sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("bytes=\(start)-\(start + Self.blockSize - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (temporaryURL, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try Task.checkCancellation()
        guard !canceled, let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard response.statusCode == 200 || response.statusCode == 206 else {
            throw BMusicHTTPPlaybackError(status: response.statusCode)
        }
        let input = try FileHandle(forReadingFrom: temporaryURL)
        defer { try? input.close() }
        if response.statusCode == 200, index == 0 {
            // A server without Range support safely falls back to a complete download on disk.
            let size = try input.seekToEnd()
            guard size > 0, size <= UInt64(Int.max) else { throw URLError(.badServerResponse) }
            byteCount = Int(size)
            try input.seek(toOffset: 0)
            var offset = 0
            while let data = try input.read(upToCount: Self.blockSize), !data.isEmpty {
                try store(data, index: offset)
                offset += 1
            }
            return try readBlock(index)
        }
        guard response.statusCode == 206,
              let range = Self.contentRange(response.value(forHTTPHeaderField: "Content-Range")),
              range.start == start, range.end >= start,
              range.end < range.total, range.end - start < Self.blockSize,
              byteCount == 0 || byteCount == range.total else {
            throw URLError(.badServerResponse)
        }
        let data = try input.readToEnd() ?? Data()
        guard data.count == range.end - range.start + 1,
              data.count == min(Self.blockSize, range.total - start) else { throw URLError(.badServerResponse) }
        byteCount = range.total
        try store(data, index: index)
        return data
    }

    static func contentRange(_ header: String?) -> (start: Int, end: Int, total: Int)? {
        guard let header, header.hasPrefix("bytes ") else { return nil }
        let parts = header.dropFirst(6).split(separator: "/")
        guard parts.count == 2, let total = Int(parts[1]), total > 0 else { return nil }
        let bounds = parts[0].split(separator: "-")
        guard bounds.count == 2, let start = Int(bounds[0]), let end = Int(bounds[1]), start >= 0 else { return nil }
        return (start, end, total)
    }

    deinit {
        BMusicProgressiveTemporaryFiles.remove(fileURL.path)
        try? file.close()
        try? FileManager.default.removeItem(at: fileURL)
    }
}

private actor BMusicStreamDeliveryGate {
    private let capacity = 2 * BMusicProgressiveResource.blockSize
    private var available = 2 * BMusicProgressiveResource.blockSize

    func acquire(_ count: Int) async throws {
        while available < count {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try Task.checkCancellation()
        available -= count
    }

    func release(_ count: Int) { available = min(capacity, available + count) }
    func reset() { available = capacity }
}

// A private URL scheme routes the library's MP4 probes and seeks through the same cache.
final class BMusicStreamURLProtocol: URLProtocol, @unchecked Sendable {
    private struct Binding {
        let resource: BMusicProgressiveResource
        let gate = BMusicStreamDeliveryGate()
    }
    private static let lock = NSLock()
    private static var resources: [String: Binding] = [:]
    private var work: Task<Void, Never>?

    static func register(_ resource: BMusicProgressiveResource) -> URL {
        let id = UUID().uuidString.lowercased()
        lock.lock()
        resources[id] = Binding(resource: resource)
        lock.unlock()
        return URL(string: "bmusic-stream://\(id)/audio.m4a")!
    }

    static func unregister(_ url: URL) {
        lock.lock()
        resources[url.host ?? ""] = nil
        lock.unlock()
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BMusicStreamURLProtocol.self] + (configuration.protocolClasses ?? [])
        configuration.networkServiceType = .avStreaming
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return configuration
    }

    private static func binding(for url: URL) -> Binding? {
        lock.lock()
        defer { lock.unlock() }
        return resources[url.host ?? ""]
    }

    static func bytesConsumed(url: String, count: Int) {
        guard let url = URL(string: url), let binding = binding(for: url) else { return }
        Task { await binding.gate.release(count) }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "bmusic-stream" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let binding = Self.binding(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let resource = binding.resource
                let isPlaybackBody = request.value(forHTTPHeaderField: "X-BMusic-Stream-Body") == "1"
                    && request.value(forHTTPHeaderField: "Range") != "bytes=0-1"
                if isPlaybackBody { await binding.gate.reset() }
                let total = try await resource.length()
                let bounds = try Self.requestedRange(request.value(forHTTPHeaderField: "Range"), total: total)
                let partial = request.value(forHTTPHeaderField: "Range") != nil
                var headers = ["Content-Type": "audio/mp4", "Accept-Ranges": "bytes",
                               "Content-Length": "\(bounds.count)"]
                if partial { headers["Content-Range"] = "bytes \(bounds.lowerBound)-\(bounds.upperBound - 1)/\(total)" }
                let response = HTTPURLResponse(url: url, statusCode: partial ? 206 : 200,
                                               httpVersion: "HTTP/1.1", headerFields: headers)!
                try Task.checkCancellation()
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                var offset = bounds.lowerBound
                while offset < bounds.upperBound {
                    try Task.checkCancellation()
                    let data = try await resource.block(offset / BMusicProgressiveResource.blockSize)
                    let local = offset % BMusicProgressiveResource.blockSize
                    let count = min(data.count - local, bounds.upperBound - offset)
                    guard count > 0 else { throw URLError(.badServerResponse) }
                    if isPlaybackBody { try await binding.gate.acquire(count) }
                    try Task.checkCancellation()
                    client?.urlProtocol(self, didLoad: data.subdata(in: local..<(local + count)))
                    offset += count
                }
                try Task.checkCancellation()
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                if !Task.isCancelled { client?.urlProtocol(self, didFailWithError: error) }
            }
        }
    }

    override func stopLoading() { work?.cancel() }

    static func requestedRange(_ header: String?, total: Int) throws -> Range<Int> {
        guard total > 0 else { throw URLError(.badServerResponse) }
        guard let header else { return 0..<total }
        guard header.hasPrefix("bytes="), !header.contains(",") else { throw URLError(.badServerResponse) }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[0]), start >= 0, start < total else {
            throw URLError(.badServerResponse)
        }
        let end: Int
        if parts[1].isEmpty { end = total - 1 }
        else if let value = Int(parts[1]), value >= start { end = min(total - 1, value) }
        else { throw URLError(.badServerResponse) }
        return start..<(end + 1)
    }
}
