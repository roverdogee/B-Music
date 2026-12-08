import Foundation

// Standalone dependencies for compiling the production API client without the UI or Keychain.
final class CookieStore {
    private let lock = NSLock()
    private var cookie = "SESSDATA=test-credential-secret; buvid3=test-device-secret"
    func read() -> String { lock.withLock { cookie } }
    func write(_ cookie: String) throws { lock.withLock { self.cookie = cookie } }
}

enum BMusicResultSort {
    case `default`, latest
    var biliSearchOrder: String { self == .latest ? "pubdate" : "totalrank" }
    var biliSpaceOrder: String { self == .latest ? "pubdate" : "click" }
}

final class SearchCheckProtocol: URLProtocol {
    enum Mode { case blocked, success, users, badKeys, navBlocked, timeout }
    private static let lock = NSLock()
    private static var mode: Mode = .blocked
    private static var requests: [URLRequest] = []
    private static var onNav: (() -> Void)?
    static func reset(_ mode: Mode, onNav: (() -> Void)? = nil) { lock.withLock { self.mode = mode; requests = []; self.onNav = onNav } }
    static func captured() -> [URLRequest] { lock.withLock { requests } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let mode = Self.lock.withLock { Self.requests.append(request); return Self.mode }
        let isNav = request.url!.path.hasSuffix("/nav")
        if mode == .timeout {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let json: String
        if isNav {
            Thread.sleep(forTimeInterval: 0.03)
            let onNav = Self.lock.withLock { Self.onNav }
            onNav?()
            json = mode == .badKeys ? #"{"code":0,"data":{}}"#
                : #"{"code":0,"data":{"isLogin":true,"wbi_img":{"img_url":"https://example.com/abcdefghijklmnopqrstuvwxyz123456.png","sub_url":"https://example.com/123456abcdefghijklmnopqrstuvwxyz.png"}}}"#
        } else {
            if mode == .users {
                json = #"{"code":0,"data":{"numPages":2,"result":[{"mid":123,"uname":"音乐UP","fans":1234567,"upic":"//i1.hdslb.com/avatar.jpg"},{"mid":123,"uname":"duplicate"},{"mid":"456","uname":"另一个UP","fans":"42","upic":"file:///secret"},{"mid":0,"uname":"invalid"}]}}"#
            } else {
                json = mode == .success ? #"{"code":0,"data":{"result":[]}}"#
                    : #"{"code":-412,"message":"test-response-secret","data":{"v_voucher":"test-voucher-secret"}}"#
            }
        }
        let status = isNav ? (mode == .navBlocked ? 412 : 200) : ([.success, .users].contains(mode) ? 200 : 412)
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
            httpVersion: nil, headerFields: ["Set-Cookie": "buvid4=test-response-cookie-secret; Path=/; Domain=.bilibili.com"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct SearchDiagnosticsChecks {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let diagnostics = BMusicSearchDiagnostics(directory: directory, maximumBytes: 1024)
        let names = BMusicSearchDiagnostics.cookieNames("SESSDATA=secret; buvid3=device; SESSDATA=duplicate; bad/name=value")
        precondition(names == ["SESSDATA", "buvid3"])
        func cookie(_ name: String, _ value: String, domain: String = ".bilibili.com", expired: Bool = false) -> HTTPCookie {
            HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/",
                .expires: Date().addingTimeInterval(expired ? -60 : 3600)])!
        }
        let merged = BiliApiClient.mergedDeviceCookie(stored: "SESSDATA=account-secret; buvid3=existing-secret", available: [
            cookie("SESSDATA", "stale-account-secret"), cookie("buvid3", "other-device-secret"),
            cookie("buvid4", "device-secret"), cookie("_uuid", "foreign-secret", domain: ".example.com"),
            cookie("buvid_fp", "expired-secret", expired: true)
        ])
        precondition(merged == "SESSDATA=account-secret; buvid3=existing-secret; buvid4=device-secret")
        let response = HTTPURLResponse(url: URL(string: "https://api.bilibili.com/test")!, statusCode: 412,
            httpVersion: nil, headerFields: ["Set-Cookie": "buvid3=test-cookie-secret; Path=/"])!
        let fields = BMusicSearchDiagnostics.responseFields(data: Data(#"{"code":-412,"message":"test-body-secret","data":{"v_voucher":"test-voucher-secret"}}"#.utf8), response: response)
        precondition(fields["apiCode"] as? Int == -412)
        precondition(fields["hasVerificationChallenge"] as? Bool == true)
        diagnostics.record("check", id: "safe-id", fields: fields)
        diagnostics.flush()
        let first = try String(contentsOf: directory.appendingPathComponent("search.jsonl"), encoding: .utf8)
        precondition(!first.contains("secret"))
        for _ in 0..<30 { diagnostics.record("rotation", id: "safe-id") }
        diagnostics.flush()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        precondition(files.count == 2)
        for file in files {
            let bytes = try Data(contentsOf: file)
            precondition(bytes.count <= 1024)
            for line in bytes.split(separator: 0x0a) { _ = try JSONSerialization.jsonObject(with: Data(line)) }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchCheckProtocol.self]
        config.httpCookieStorage?.setCookie(cookie("buvid4", "device-secret"))
        config.httpCookieStorage?.setCookie(cookie("SESSDATA", "stale-account-secret"))
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let apiDirectory = directory.appendingPathComponent("api")
        let apiDiagnostics = BMusicSearchDiagnostics(directory: apiDirectory)
        let client = BiliApiClient(cookieStore: CookieStore(), session: session, diagnostics: apiDiagnostics)
        do {
            _ = try await client.search(keyword: "test-keyword-secret")
            preconditionFailure("HTTP 412 must still throw; diagnostics must not change behavior")
        } catch {
            guard case BiliApiError.requestBlocked = error else { throw error }
        }
        apiDiagnostics.flush()
        let trace = try String(contentsOf: apiDirectory.appendingPathComponent("search.jsonl"), encoding: .utf8)
        precondition(!trace.contains("secret"), "Never log keywords, cookie values, signatures or response bodies")
        let entries = try trace.split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any]
        }
        precondition(Set(entries.compactMap { $0["requestID"] as? String }).count == 1)
        precondition(entries.contains { $0["event"] as? String == "wbi.keys" && $0["available"] as? Bool == true })
        precondition(entries.contains { $0["event"] as? String == "search.request" && $0["hasWRid"] as? Bool == true })
        precondition(entries.contains { $0["event"] as? String == "search.response" && $0["status"] as? Int == 412 })

        SearchCheckProtocol.reset(.success)
        let store = CookieStore()
        let cachedClient = BiliApiClient(cookieStore: store, session: session, diagnostics: apiDiagnostics)
        async let firstSearch = cachedClient.search(keyword: "test-keyword-secret")
        async let secondSearch = cachedClient.search(keyword: "other-keyword-secret", page: 2)
        _ = try await (firstSearch, secondSearch)
        var captured = SearchCheckProtocol.captured()
        precondition(captured.filter { $0.url!.path.hasSuffix("/nav") }.count == 1, "Concurrent searches share WBI loading")
        let searches = captured.filter { !$0.url!.path.hasSuffix("/nav") }
        precondition(searches.count == 2)
        precondition(searches.allSatisfy { $0.url!.path == "/x/web-interface/wbi/search/type" })
        precondition(searches.allSatisfy {
            let header = $0.value(forHTTPHeaderField: "Cookie") ?? ""
            return header.contains("buvid4=") && header.contains("SESSDATA=test-credential-secret") && !header.contains("stale-account-secret")
        }, "Search sends device cookies without replacing the Keychain account")
        try store.write("SESSDATA=changed-account-secret")
        _ = try await cachedClient.search(keyword: "test-keyword-secret")
        captured = SearchCheckProtocol.captured()
        precondition(captured.filter { $0.url!.path.hasSuffix("/nav") }.count == 2, "Changed account refreshes keys")

        for mode in [SearchCheckProtocol.Mode.badKeys, .navBlocked, .timeout] {
            SearchCheckProtocol.reset(mode)
            let failingClient = BiliApiClient(cookieStore: CookieStore(), session: session, diagnostics: apiDiagnostics)
            do {
                _ = try await failingClient.search(keyword: "test-keyword-secret")
                preconditionFailure("Invalid WBI loading must fail before search")
            } catch {}
            precondition(SearchCheckProtocol.captured().allSatisfy { $0.url!.path.hasSuffix("/nav") })
        }
        SearchCheckProtocol.reset(.success, onNav: { try? store.write("SESSDATA=another-account-secret") })
        let changingClient = BiliApiClient(cookieStore: store, session: session, diagnostics: apiDiagnostics)
        do {
            _ = try await changingClient.search(keyword: "test-keyword-secret")
            preconditionFailure("Changing login during WBI loading must cancel the old search")
        } catch is CancellationError {}
        precondition(SearchCheckProtocol.captured().count == 1)
        SearchCheckProtocol.reset(.users)
        let userClient = BiliApiClient(cookieStore: CookieStore(), session: session, diagnostics: apiDiagnostics)
        let userPage = try await userClient.searchUsers(keyword: "test-keyword-secret")
        precondition(userPage.users.map(\.id) == [123, 456])
        precondition(userPage.users[0].avatarURL?.scheme == "https")
        precondition(userPage.users[1].avatarURL == nil)
        precondition(userPage.users[0].followerCount == 1234567)
        precondition(userPage.users[0].followerCountText == "粉丝 1,234,567")
        precondition(userPage.users[1].followerCount == 42)
        for invalid in [NSNull(), -1, "not-a-number"] as [Any] {
            let user = BiliUserSearchResult(row: ["mid": 789, "uname": "UP", "fans": invalid])!
            precondition(user.followerCount == nil && user.followerCountText == "粉丝数未知")
        }
        let zeroFans = BiliUserSearchResult(row: ["mid": 789, "uname": "UP", "fans": 0])!
        precondition(zeroFans.followerCountText == "粉丝 0")
        precondition(userPage.hasMore)
        let userPage2 = try await userClient.searchUsers(keyword: "test-keyword-secret", page: 2)
        precondition(!userPage2.hasMore)
        let userRequest = SearchCheckProtocol.captured().last!
        let query = URLComponents(url: userRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(query.contains { $0.name == "search_type" && $0.value == "bili_user" })
        precondition(query.contains { $0.name == "order" && $0.value == "0" })
        SearchCheckProtocol.reset(.success)
        let spaceClient = BiliApiClient(cookieStore: CookieStore(), session: session, diagnostics: apiDiagnostics)
        _ = try await spaceClient.spaceVideos(mid: 123)
        let spaceRequest = SearchCheckProtocol.captured().last!
        precondition(spaceRequest.url!.path == "/x/space/wbi/arc/search")
        precondition(spaceRequest.value(forHTTPHeaderField: "Cookie")?.contains("buvid4=device-secret") == true)
        SearchCheckProtocol.reset(.blocked)
        do {
            _ = try await spaceClient.spaceVideos(mid: 123)
            preconditionFailure("UP submissions must classify HTTP 412")
        } catch {
            guard case BiliApiError.requestBlocked = error else { throw error }
        }
        SearchCheckProtocol.reset(.success, onNav: {
            session.configuration.httpCookieStorage?.setCookie(cookie("buvid4", "refreshed-device-secret"))
        })
        let refreshingSpace = BiliApiClient(cookieStore: store, session: session, diagnostics: apiDiagnostics)
        _ = try await refreshingSpace.spaceVideos(mid: 123)
        precondition(SearchCheckProtocol.captured().last!.value(forHTTPHeaderField: "Cookie")?.contains("buvid4=refreshed-device-secret") == true)
        SearchCheckProtocol.reset(.success, onNav: { try? store.write("SESSDATA=space-changed-account-secret") })
        let switchingSpace = BiliApiClient(cookieStore: store, session: session, diagnostics: apiDiagnostics)
        do {
            _ = try await switchingSpace.spaceVideos(mid: 123)
            preconditionFailure("Account changes must cancel the previous UP request")
        } catch is CancellationError {}
        precondition(SearchCheckProtocol.captured().count == 1)
        let emptyUsers = try BiliUserSearchPage(response: ["data": ["numResults": 0]], page: 1, pageSize: 20)
        precondition(emptyUsers.users.isEmpty && !emptyUsers.hasMore)
        do {
            _ = try BiliUserSearchPage(response: ["data": ["v_voucher": "test-voucher-secret"]], page: 1, pageSize: 20)
            preconditionFailure("Verification must not be displayed as empty users")
        } catch {}
        apiDiagnostics.flush()
        let fullTrace = try String(contentsOf: apiDirectory.appendingPathComponent("search.jsonl"), encoding: .utf8)
        precondition(!fullTrace.contains("secret"))
        print("PASS: search diagnostics, scoped Cookie merging, WBI reuse, account changes, failures, UP search query, pagination, UID deduplication, empty results and avatar URLs")
    }
}
