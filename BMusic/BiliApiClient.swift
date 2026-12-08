import Foundation
import CryptoKit
import os

// Keep a small, credential-free trace even when unified info logs are not persisted.
final class BMusicSearchDiagnostics {
    static let shared = BMusicSearchDiagnostics()
    private let queue = DispatchQueue(label: "com.bmusic.search-diagnostics", qos: .utility)
    private let logger = Logger(subsystem: "com.b.music.ios", category: "SearchDiagnostics")
    private let directory: URL
    private let maximumBytes: Int
    private let runID = UUID().uuidString

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BMusicDiagnostics", isDirectory: true), maximumBytes: Int = 256 * 1024) {
        self.directory = directory
        self.maximumBytes = maximumBytes
    }

    func record(_ event: String, id: String, fields: [String: Any] = [:]) {
        var entry = fields
        entry["event"] = event
        entry["requestID"] = id
        entry["runID"] = runID
        entry["timestamp"] = Date().timeIntervalSince1970
        guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        logger.notice("\(line, privacy: .public)")
        queue.async { [self] in
            do {
                let manager = FileManager.default
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                let current = directory.appendingPathComponent("search.jsonl")
                let previous = directory.appendingPathComponent("search.previous.jsonl")
                let size = (try? manager.attributesOfItem(atPath: current.path)[.size] as? NSNumber)?.intValue ?? 0
                if size + data.count + 1 > maximumBytes, manager.fileExists(atPath: current.path) {
                    if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
                    try manager.moveItem(at: current, to: previous)
                }
                if !manager.fileExists(atPath: current.path) {
                    guard manager.createFile(atPath: current.path, contents: nil) else { return }
                }
                let handle = try FileHandle(forWritingTo: current)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data + Data([0x0a]))
            } catch {
                logger.error("Could not write search diagnostics")
            }
        }
    }

    func flush() { queue.sync {} }

    static func cookieNames(_ cookie: String) -> [String] {
        Array(Set(cookie.split(separator: ";").compactMap { part -> String? in
            guard let separator = part.firstIndex(of: "=") else { return nil }
            let name = part[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80,
                  name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.")).contains($0) }) else { return nil }
            return name
        })).sorted()
    }

    static func responseFields(data: Data, response: URLResponse) -> [String: Any] {
        let http = response as? HTTPURLResponse
        var fields: [String: Any] = ["status": http?.statusCode ?? 0, "bytes": data.count]
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let prefix = String(decoding: data.prefix(512), as: UTF8.self).lowercased()
        fields["bodyKind"] = root != nil ? "json" : (prefix.contains("<html") || prefix.contains("<!doctype html") ? "html" : "other")
        if let code = root?["code"] as? NSNumber { fields["apiCode"] = code }
        let payload = root?["data"] as? [String: Any]
        fields["hasVerificationChallenge"] = payload?["v_voucher"] != nil || root?["v_voucher"] != nil
        if let results = payload?["result"] as? [Any] { fields["resultCount"] = results.count }
        if let loggedIn = payload?["isLogin"] as? Bool { fields["isLogin"] = loggedIn }
        if let http, let url = http.url {
            let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            fields["setCookieNames"] = Array(Set(HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).map(\.name))).sorted()
        }
        return fields
    }
}

enum BiliApiError: LocalizedError {
    case invalidRequest
    case unsupportedQuery(String)
    case invalidResponse(String)
    case requestBlocked
    case httpStatus(Int)
    case apiFailure(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidRequest:
            return "Invalid Bilibili API request"
        case .unsupportedQuery(let query):
            return "Unsupported Bilibili API query: \(query)"
        case .invalidResponse(let message):
            return message
        case .requestBlocked:
            return "B 站暂时拦截了请求（412），请稍后再试。"
        case .httpStatus(let status):
            return "B 站请求失败（HTTP \(status)）。"
        case .apiFailure(let code, let message):
            return "B 站请求失败（\(code)）：\(message)"
        }
    }
}

private actor BiliWbiKeyCache {
    typealias Keys = (imgKey: String, subKey: String)
    private var cached: (cookie: String, keys: Keys, expires: TimeInterval)?
    private var pending: (id: UUID, cookie: String, task: Task<Keys, Error>)?

    func keys(cookie: String, load: @escaping () async throws -> Keys) async throws -> Keys {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached, cached.cookie == cookie, cached.expires > now { return cached.keys }
        if let pending, pending.cookie == cookie { return try await pending.task.value }
        let id = UUID()
        let task = Task { try await load() }
        pending = (id, cookie, task)
        do {
            let keys = try await task.value
            if pending?.id == id {
                cached = (cookie, keys, ProcessInfo.processInfo.systemUptime + 30)
                pending = nil
            }
            return keys
        } catch {
            if pending?.id == id { pending = nil }
            throw error
        }
    }
}

struct BiliEndpoint {
    let path: String
    let defaults: [String: Any]
}

struct BiliUserSearchResult: Identifiable {
    let id: Int
    let name: String
    let avatarURL: URL?
    let followerCount: Int?

    var followerCountText: String {
        guard let followerCount else { return "粉丝数未知" }
        return "粉丝 \(followerCount.formatted(.number.locale(Locale(identifier: "zh_CN"))))"
    }

    init?(row: [String: Any]) {
        let mid = (row["mid"] as? NSNumber)?.intValue ?? Int(row["mid"] as? String ?? "") ?? 0
        let name = (row["uname"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard mid > 0, !name.isEmpty else { return nil }
        self.id = mid
        self.name = name
        let fans = (row["fans"] as? Int) ?? Int(row["fans"] as? String ?? "")
        self.followerCount = fans.flatMap { $0 >= 0 ? $0 : nil }
        let image = row["upic"] as? String ?? ""
        var components = URLComponents(string: image.hasPrefix("//") ? "https:" + image : image)
        if components?.scheme == "http" { components?.scheme = "https" }
        self.avatarURL = components?.scheme == "https" && components?.host != nil ? components?.url : nil
    }
}

struct BiliUserSearchPage {
    let users: [BiliUserSearchResult]
    let hasMore: Bool

    init(response: Any, page: Int, pageSize: Int) throws {
        guard let root = response as? [String: Any], let data = root["data"] as? [String: Any] else {
            throw BiliApiError.invalidResponse("B 站返回了无效的 UP 主搜索结果。")
        }
        guard data["v_voucher"] == nil else {
            throw BiliApiError.invalidResponse("B 站要求验证，请先在网页登录页面完成验证后重试。")
        }
        let rows: [[String: Any]]
        if let results = data["result"] as? [[String: Any]] { rows = results }
        else if (data["numResults"] as? NSNumber)?.intValue == 0 { rows = [] }
        else { throw BiliApiError.invalidResponse("B 站返回了无效的 UP 主搜索结果。") }
        var seen: Set<Int> = []
        self.users = rows.compactMap(BiliUserSearchResult.init).filter { seen.insert($0.id).inserted }
        if let pages = (data["numPages"] as? NSNumber)?.intValue {
            self.hasMore = !users.isEmpty && page < pages
        } else {
            self.hasMore = !users.isEmpty && rows.count >= pageSize
        }
    }
}

final class BiliApiClient {
    private let baseURL = URL(string: "https://api.bilibili.com")!
    private let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    private let logger = Logger(subsystem: "com.b.music.ios", category: "BiliApi")
    private let cookieStore: CookieStore
    private let session: URLSession
    private let diagnostics: BMusicSearchDiagnostics
    private let wbiKeyCache = BiliWbiKeyCache()
    private let mixinKeyEncTab = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    init(cookieStore: CookieStore, session: URLSession = .shared, diagnostics: BMusicSearchDiagnostics = .shared) {
        self.cookieStore = cookieStore
        self.session = session
        self.diagnostics = diagnostics
    }

    func request(payload: [String: Any]) async throws -> Any {
        guard let query = payload["contentScriptQuery"] as? String else {
            throw BiliApiError.invalidRequest
        }

        let endpoint = try endpoint(for: query)
        var params = endpoint.defaults
        for (key, value) in payload where key != "contentScriptQuery" {
            params[key] = value
        }

        let cookie = query == "search" ? searchCookie() : cookieStore.read()
        var components = URLComponents(url: baseURL.appendingPathComponent(endpoint.path), resolvingAgainstBaseURL: false)
        if query == "search" {
            components?.percentEncodedQuery = try await signedWbiQuery(params: params, cookie: cookie)
        } else {
            components?.queryItems = params
                .filter { key, value in
                    if value is NSNull {
                        return false
                    }
                    if let text = value as? String, text.isEmpty, key != "keyword" {
                        return false
                    }
                    return true
                }
                .map { URLQueryItem(name: $0.key, value: stringify($0.value)) }
        }

        guard let url = components?.url else {
            throw BiliApiError.invalidRequest
        }
        logRequest(query: query, url: url, cookie: cookie)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")

        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }
        logResponse(query: query, statusCode: httpResponse.statusCode, data: data)
        guard (200..<300).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 412 { throw BiliApiError.requestBlocked }
            throw BiliApiError.httpStatus(httpResponse.statusCode)
        }

        if let httpResponse = response as? HTTPURLResponse,
           let setCookie = httpResponse.value(forHTTPHeaderField: "Set-Cookie"),
           !setCookie.isEmpty,
           cookie.isEmpty {
            try? cookieStore.write(setCookie)
        }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BiliApiError.invalidResponse("Bilibili API returned a non-JSON response")
        }

        if query != "search", let root = object as? [String: Any],
           let code = root["code"] as? NSNumber, code.intValue != 0 {
            if code.intValue == -412 { throw BiliApiError.requestBlocked }
            throw BiliApiError.apiFailure(code.intValue, root["message"] as? String ?? "资源暂不可用")
        }

        if query == "search",
           !cookie.isEmpty,
           let dict = object as? [String: Any],
           let code = dict["code"] as? NSNumber,
           code.intValue != 0 {
            return try await requestWithoutCookie(url: url)
        }

        return object
    }

    func debugSearch(keyword: String) async -> [String: Any] {
        let searchEndpoint: BiliEndpoint
        do {
            searchEndpoint = try endpoint(for: "search")
        } catch {
            return ["error": error.localizedDescription]
        }

        var params = searchEndpoint.defaults
        params["keyword"] = keyword
        params["page"] = 1
        params["page_size"] = 5

        let cookie = searchCookie()
        var report: [String: Any] = [
            "keyword": keyword,
            "hasCookie": !cookie.isEmpty,
            "cookieLength": cookie.count,
            "userAgent": desktopUserAgent
        ]

        do {
            let keys = try await wbiKeys(cookie: cookie)
            report["hasWbiKeys"] = !keys.imgKey.isEmpty && !keys.subKey.isEmpty
            report["imgKeyLength"] = keys.imgKey.count
            report["subKeyLength"] = keys.subKey.count

            let signedQuery = try await signedWbiQuery(params: params, cookie: cookie)
            report["hasWts"] = signedQuery.contains("wts=")
            report["hasWRid"] = signedQuery.contains("w_rid=")
            report["queryPreview"] = redactSignature(in: signedQuery)

            var components = URLComponents(url: baseURL.appendingPathComponent(searchEndpoint.path), resolvingAgainstBaseURL: false)
            components?.percentEncodedQuery = signedQuery
            guard let url = components?.url else {
                report["error"] = "Invalid signed URL"
                return report
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
            if !cookie.isEmpty {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }

            let (data, response) = try await session.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            report["httpStatus"] = statusCode
            report["responsePreview"] = String(text.prefix(800))

            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                report["code"] = (json["code"] as? NSNumber)?.intValue ?? json["code"] ?? NSNull()
                report["message"] = json["message"] as? String ?? ""
                if let data = json["data"] as? [String: Any],
                   let result = data["result"] as? [Any] {
                    report["resultCount"] = result.count
                }
            } else {
                report["json"] = false
            }
        } catch {
            report["error"] = error.localizedDescription
        }

        return report
    }

    func search(keyword: String, page: Int = 1, pageSize: Int = 20, order: BMusicResultSort = .default) async throws -> Any {
        try await searchResponse(keyword: keyword, page: page, pageSize: pageSize, searchType: "video", order: order.biliSearchOrder)
    }

    func searchUsers(keyword: String, page: Int = 1, pageSize: Int = 20) async throws -> BiliUserSearchPage {
        let response = try await searchResponse(keyword: keyword, page: page, pageSize: pageSize, searchType: "bili_user", order: "0")
        return try BiliUserSearchPage(response: response, page: page, pageSize: pageSize)
    }

    private func searchResponse(keyword: String, page: Int, pageSize: Int, searchType: String, order: String) async throws -> Any {
        let diagnosticID = UUID().uuidString
        diagnostics.record("search.begin", id: diagnosticID, fields: ["page": page, "pageSize": pageSize, "searchType": searchType])
        let searchEndpoint = try endpoint(for: "search")
        var params = searchEndpoint.defaults
        params["keyword"] = keyword
        params["page"] = page
        params["page_size"] = pageSize
        params["order"] = order
        params["search_type"] = searchType

        let accountSnapshot = cookieStore.read()
        let cookie = searchCookie()
        var components = URLComponents(url: baseURL.appendingPathComponent(searchEndpoint.path), resolvingAgainstBaseURL: false)
        components?.percentEncodedQuery = try await signedWbiQuery(params: params, cookie: cookie, diagnosticID: diagnosticID)

        guard let url = components?.url else {
            throw BiliApiError.invalidRequest
        }

        try Task.checkCancellation()
        guard accountSnapshot == cookieStore.read() else { throw CancellationError() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        let currentCookie = searchCookie()
        if !currentCookie.isEmpty {
            request.setValue(currentCookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await diagnosedData(for: request, id: diagnosticID, stage: "search")
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 412 { throw BiliApiError.requestBlocked }
            throw BiliApiError.invalidResponse("Bilibili API returned HTTP \(httpResponse.statusCode)")
        }

        return try decodeVideoListResponse(data)
    }

    func resolveBVID(from input: String) async throws -> String? {
        if let bvid = Self.firstBVID(in: input) {
            return bvid
        }

        guard let url = Self.firstBilibiliURL(in: input),
              let host = url.host?.lowercased(),
              host == "b23.tv" || host.hasSuffix(".b23.tv")
        else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        if let finalURL = response.url,
           let bvid = Self.firstBVID(in: finalURL.absoluteString) {
            return bvid
        }

        guard let pageText = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.firstBVID(in: pageText)
    }

    func spaceVideos(mid: Int, page: Int = 1, pageSize: Int = 30, order: BMusicResultSort = .latest) async throws -> Any {
        let params: [String: Any] = [
            "mid": mid,
            "pn": page,
            "ps": pageSize,
            "tid": 0,
            "keyword": "",
            "order": order.biliSpaceOrder,
            "platform": "web",
            "web_location": 1550101
        ]

        let accountSnapshot = cookieStore.read()
        let cookie = searchCookie()
        var components = URLComponents(url: baseURL.appendingPathComponent("/x/space/wbi/arc/search"), resolvingAgainstBaseURL: false)
        components?.percentEncodedQuery = try await signedWbiQuery(params: params, cookie: cookie)
        try Task.checkCancellation()
        guard accountSnapshot == cookieStore.read() else { throw CancellationError() }

        guard let url = components?.url else {
            throw BiliApiError.invalidRequest
        }

        logger.info("Space videos request mid=\(mid, privacy: .public) page=\(page, privacy: .public) pageSize=\(pageSize, privacy: .public)")

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://space.bilibili.com/\(mid)/video", forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        let currentCookie = searchCookie()
        if !currentCookie.isEmpty {
            request.setValue(currentCookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 412 { throw BiliApiError.requestBlocked }
            throw BiliApiError.httpStatus(httpResponse.statusCode)
        }

        return try decodeVideoListResponse(data)
    }

    func musicRanking(rid: Int, limit: Int = 30) async throws -> Any {
        var components = URLComponents(url: baseURL.appendingPathComponent("/x/web-interface/ranking/v2"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "rid", value: String(rid)),
            URLQueryItem(name: "type", value: "all")
        ]

        guard let url = components?.url else {
            throw BiliApiError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://www.bilibili.com/v/music", forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")

        let cookie = cookieStore.read()
        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }

        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BiliApiError.invalidResponse("Bilibili API returned a non-JSON response")
        }
    }

    func musicToplistPeriods(listType: Int = 1) async throws -> Any {
        try await publicJSON(
            path: "/x/copyright-music-publicity/toplist/all_period",
            queryItems: [URLQueryItem(name: "list_type", value: String(listType))],
            referer: "https://www.bilibili.com/v/popular/music"
        )
    }

    func musicToplistMusicList(listID: Int) async throws -> Any {
        try await publicJSON(
            path: "/x/copyright-music-publicity/toplist/music_list",
            queryItems: [URLQueryItem(name: "list_id", value: String(listID))],
            referer: "https://www.bilibili.com/v/popular/music"
        )
    }

    private func requestWithoutCookie(url: URL) async throws -> Any {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }

        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BiliApiError.invalidResponse("Bilibili API returned a non-JSON response")
        }
    }

    private func publicJSON(path: String, queryItems: [URLQueryItem], referer: String) async throws -> Any {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems

        guard let url = components?.url else {
            throw BiliApiError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")

        let cookie = cookieStore.read()
        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            throw BiliApiError.invalidResponse("Bilibili API returned an invalid response")
        }

        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BiliApiError.invalidResponse("Bilibili API returned a non-JSON response")
        }
    }

    private func decodeVideoListResponse(_ data: Data) throws -> Any {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let root = object as? [String: Any], let code = root["code"] as? NSNumber else {
            throw BiliApiError.invalidResponse("B 站返回了无效的列表数据。")
        }
        guard code.intValue == 0 else {
            if code.intValue == -412 { throw BiliApiError.requestBlocked }
            let message = root["message"] as? String ?? "请稍后重试"
            throw BiliApiError.apiFailure(code.intValue, message)
        }
        return object
    }

    private func logRequest(query: String, url: URL, cookie: String) {
        guard query == "search" else {
            return
        }

        diagnostics.record("legacySearch.request", id: UUID().uuidString, fields: [
            "path": url.path, "cookieNames": BMusicSearchDiagnostics.cookieNames(cookie)
        ])
    }

    private func logResponse(query: String, statusCode: Int, data: Data) {
        guard query == "search" else {
            return
        }

        diagnostics.record("legacySearch.response", id: UUID().uuidString, fields: [
            "status": statusCode, "bytes": data.count
        ])
    }

    private func diagnosedData(for request: URLRequest, id: String, stage: String) async throws -> (Data, URLResponse) {
        let start = ProcessInfo.processInfo.systemUptime
        let storedBefore = cookieStore.read()
        let sharedBefore = session.configuration.httpCookieStorage?.cookies(for: request.url!) ?? []
        let queryNames = Set(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? [])
        diagnostics.record("\(stage).request", id: id, fields: [
            "path": request.url?.path ?? "", "hasWts": queryNames.contains("wts"), "hasWRid": queryNames.contains("w_rid"),
            "explicitCookieNames": BMusicSearchDiagnostics.cookieNames(request.value(forHTTPHeaderField: "Cookie") ?? ""),
            "storedCookieNames": BMusicSearchDiagnostics.cookieNames(storedBefore),
            "sharedCookieNames": Array(Set(sharedBefore.map(\.name))).sorted(),
            "supplementedCookieNames": Array(Set(BMusicSearchDiagnostics.cookieNames(request.value(forHTTPHeaderField: "Cookie") ?? ""))
                .subtracting(BMusicSearchDiagnostics.cookieNames(storedBefore))).sorted(),
            "automaticallyHandlesCookies": request.httpShouldHandleCookies,
            "sessionAcceptsCookies": session.configuration.httpShouldSetCookies
        ])
        do {
            let (data, response) = try await session.data(for: request)
            var fields = BMusicSearchDiagnostics.responseFields(data: data, response: response)
            let sharedAfter = session.configuration.httpCookieStorage?.cookies(for: request.url!) ?? []
            // Compare values only in memory; never serialize cookie values or value hashes.
            func values(_ cookies: [HTTPCookie]) -> [String: String] {
                cookies.reduce(into: [:]) { $0["\($1.domain)|\($1.path)|\($1.name)"] = $1.value }
            }
            fields["elapsedMs"] = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            fields["storedCookieChanged"] = storedBefore != cookieStore.read()
            fields["sharedCookiesChanged"] = values(sharedBefore) != values(sharedAfter)
            fields["sharedCookieNamesAfter"] = Array(Set(sharedAfter.map(\.name))).sorted()
            diagnostics.record("\(stage).response", id: id, fields: fields)
            return (data, response)
        } catch {
            let nsError = error as NSError
            diagnostics.record("\(stage).transportError", id: id, fields: [
                "errorDomain": nsError.domain, "errorCode": nsError.code,
                "elapsedMs": Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            ])
            throw error
        }
    }

    private func redactSignature(in value: String) -> String {
        value
            .replacingOccurrences(
                of: #"w_rid=[^&]+"#,
                with: "w_rid=<redacted>",
                options: .regularExpression
            )
    }

    private static func firstBVID(in value: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)BV[0-9A-Za-z]{10}"#),
              let match = regex.firstMatch(
                in: value,
                range: NSRange(value.startIndex..<value.endIndex, in: value)
              ),
              let range = Range(match.range, in: value)
        else {
            return nil
        }

        let matched = String(value[range])
        return "BV" + matched.dropFirst(2)
    }

    private static func firstBilibiliURL(in value: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }

        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return detector.matches(in: value, range: range).compactMap(\.url).first { url in
            guard let host = url.host?.lowercased() else {
                return false
            }
            return host == "b23.tv"
                || host.hasSuffix(".b23.tv")
                || host == "bilibili.com"
                || host.hasSuffix(".bilibili.com")
        }
    }

    private func endpoint(for query: String) throws -> BiliEndpoint {
        switch query {
        case "getNav":
            return BiliEndpoint(path: "/x/web-interface/nav", defaults: [:])
        case "search":
            return BiliEndpoint(
                path: "/x/web-interface/wbi/search/type",
                defaults: [
                    "page": 1,
                    "page_size": 42,
                    "platform": "pc",
                    "highlight": 1,
                    "single_column": 0,
                    "keyword": "",
                    "category_id": "",
                    "search_type": "video",
                    "dynamic_offset": 0,
                    "preload": true,
                    "com2co": true
                ]
            )
        case "getVideoInfo":
            return BiliEndpoint(path: "/x/web-interface/view", defaults: ["bvid": ""])
        case "getAudioOfVideo":
            return BiliEndpoint(path: "/x/player/playurl", defaults: ["fnval": 16, "bvid": "", "cid": 0])
        case "getSong":
            return BiliEndpoint(path: "/audio/music-service-c/web/url", defaults: ["sid": 0])
        case "getSongInfo":
            return BiliEndpoint(path: "/audio/music-service-c/web/song/info", defaults: ["sid": 0])
        default:
            throw BiliApiError.unsupportedQuery(query)
        }
    }

    private func stringify(_ value: Any) -> String {
        switch value {
        case let value as String:
            return value
        case let value as Bool:
            return value ? "true" : "false"
        case let value as NSNumber:
            return value.stringValue
        default:
            return String(describing: value)
        }
    }

    private func signedWbiQuery(params: [String: Any], cookie: String, diagnosticID: String? = nil) async throws -> String {
        let keys = try await wbiKeys(cookie: cookie, diagnosticID: diagnosticID)
        guard !keys.imgKey.isEmpty, !keys.subKey.isEmpty else {
            throw BiliApiError.invalidResponse("暂时无法获取 B 站请求签名，请稍后再试。")
        }

        var signedParams = params
        let timestamp = Int(Date().timeIntervalSince1970.rounded())
        signedParams["wts"] = timestamp

        let mixinKey = mixinKey(imgKey: keys.imgKey, subKey: keys.subKey)
        let query = encodedQuery(params: signedParams)
        let digest = Insecure.MD5.hash(data: Data((query + mixinKey).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(query)&w_rid=\(digest)"
    }

    private func wbiKeys(cookie: String, diagnosticID: String? = nil) async throws -> (imgKey: String, subKey: String) {
        let id = diagnosticID ?? UUID().uuidString
        let keys = try await wbiKeyCache.keys(cookie: cookie) {
            try await self.fetchWbiKeys(cookie: cookie, diagnosticID: id)
        }
        diagnostics.record("wbi.ready", id: id, fields: ["available": true])
        return keys
    }

    private func fetchWbiKeys(cookie: String, diagnosticID: String? = nil) async throws -> (imgKey: String, subKey: String) {
        let diagnosticID = diagnosticID ?? UUID().uuidString
        var request = URLRequest(url: baseURL.appendingPathComponent("/x/web-interface/nav"))
        request.httpMethod = "GET"
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await diagnosedData(for: request, id: diagnosticID, stage: "wbi")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 412 { throw BiliApiError.requestBlocked }
            throw BiliApiError.invalidResponse("暂时无法获取 B 站请求签名，请稍后再试。")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = json["code"] as? NSNumber, [0, -101].contains(code.intValue),
              let data = json["data"] as? [String: Any],
              let wbiImage = data["wbi_img"] as? [String: Any],
              let imageURL = wbiImage["img_url"] as? String,
              let subURL = wbiImage["sub_url"] as? String,
              resourceKey(from: imageURL).count == 32, resourceKey(from: subURL).count == 32
        else {
            diagnostics.record("wbi.keys", id: diagnosticID, fields: ["available": false])
            throw BiliApiError.invalidResponse("B 站未返回有效的请求签名信息，请稍后再试。")
        }

        diagnostics.record("wbi.keys", id: diagnosticID, fields: [
            "available": !resourceKey(from: imageURL).isEmpty && !resourceKey(from: subURL).isEmpty
        ])
        return (resourceKey(from: imageURL), resourceKey(from: subURL))
    }

    private func searchCookie() -> String {
        Self.mergedDeviceCookie(stored: cookieStore.read(), available: session.configuration.httpCookieStorage?.cookies(for: baseURL) ?? [])
    }

    static func mergedDeviceCookie(stored: String, available: [HTTPCookie]) -> String {
        // An explicit Cookie header replaces the URLSession cookie store. Supplement only
        // server-issued device cookies; Keychain remains authoritative for account cookies.
        let deviceNames: Set<String> = ["buvid3", "buvid4", "buvid_fp", "b_nut", "_uuid"]
        var names = Set(BMusicSearchDiagnostics.cookieNames(stored))
        var parts = stored.isEmpty ? [] : [stored]
        for cookie in available.sorted(by: { $0.name < $1.name }) {
            guard deviceNames.contains(cookie.name), !names.contains(cookie.name),
                  ["bilibili.com", ".bilibili.com", "api.bilibili.com"].contains(cookie.domain.lowercased()),
                  cookie.expiresDate.map({ $0 > Date() }) ?? true else { continue }
            names.insert(cookie.name)
            parts.append("\(cookie.name)=\(cookie.value)")
        }
        return parts.joined(separator: "; ")
    }

    private func resourceKey(from url: String) -> String {
        guard let last = url.split(separator: "/").last,
              let key = last.split(separator: ".").first
        else {
            return ""
        }
        return String(key)
    }

    private func mixinKey(imgKey: String, subKey: String) -> String {
        let characters = Array(imgKey + subKey)
        let mixed = mixinKeyEncTab.compactMap { index -> Character? in
            guard index < characters.count else {
                return nil
            }
            return characters[index]
        }
        return String(mixed.prefix(32))
    }

    private func encodedQuery(params: [String: Any]) -> String {
        params.keys.sorted().map { key in
            let value = sanitizedWbiValue(stringify(params[key] ?? ""))
            return "\(percentEncode(key))=\(percentEncode(value))"
        }
        .joined(separator: "&")
    }

    private func sanitizedWbiValue(_ value: String) -> String {
        value.filter { character in
            character != "!" && character != "'" && character != "(" && character != ")" && character != "*"
        }
    }

    private func percentEncode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
