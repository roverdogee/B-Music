import Foundation
import Security

final class LoginCheckProtocol: URLProtocol {
    static var status = 200
    static var payload: [String: Any] = [:]
    static var failure: URLError?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if let failure = Self.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        guard let data = try? JSONSerialization.data(withJSONObject: Self.payload) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct BMusicLoginChecks {
    static func main() async throws {
        let service = "com.b.music.login-check.\(UUID().uuidString)"
        let store = CookieStore(service: service)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginCheckProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = BiliLoginClient(cookieStore: store, session: session)

        LoginCheckProtocol.payload = ["code": 0, "data": ["isLogin": true, "uname": "Test"]]
        let success = try await client.fetchUserInfo(cookieOverride: "SESSDATA=test-session") as! [String: Any]
        try check((success["info"] as? [String: Any])?["isLogin"] as? Bool == true, "Valid login was lost")

        LoginCheckProtocol.payload = ["code": -101, "message": "not logged in"]
        let expired = try await client.fetchUserInfo(cookieOverride: "SESSDATA=test-session") as! [String: Any]
        try check((expired["info"] as? [String: Any])?["isLogin"] as? Bool == false, "Expired login was not detected")

        for payload: [String: Any] in [["code": -352, "message": "temporary rejection"], ["code": 0, "data": [:]], [:]] {
            LoginCheckProtocol.payload = payload
            try await expectFailure(client, "Temporary or malformed response was treated as logged out")
        }
        LoginCheckProtocol.status = 503
        LoginCheckProtocol.payload = ["code": -101]
        try await expectFailure(client, "HTTP failure was treated as logged out")
        LoginCheckProtocol.status = 200
        LoginCheckProtocol.failure = URLError(.timedOut)
        try await expectFailure(client, "Timeout was treated as logged out")
        LoginCheckProtocol.failure = nil
        print("PASS: authenticated/expired login, temporary server errors, malformed responses, HTTP failures and timeouts remain distinct.")
    }

    static func expectFailure(_ client: BiliLoginClient, _ message: String) async throws {
        var failed = false
        do { _ = try await client.fetchUserInfo(cookieOverride: "SESSDATA=test-session") } catch { failed = true }
        try check(failed, message)
    }

    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "BMusicLoginChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}
