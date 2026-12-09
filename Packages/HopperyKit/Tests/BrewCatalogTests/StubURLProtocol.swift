//
//  StubURLProtocol.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.07.26.
//

import Foundation
import Synchronization

/// Serves canned HTTP responses. Each test gets its own session; requests are routed to that test's handler
/// through a header, so suites can run in parallel.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status: Int
        var headers: [String: String]
        var body: Data
        /// Sends the headers and the body, then keeps the connection open without finishing, like a server that
        /// trickles bytes.
        var stalls = false
        init(status: Int = 200, headers: [String: String] = [:], body: Data = Data(), stalls: Bool = false) {
            self.status = status; self.headers = headers; self.body = body; self.stalls = stalls
        }
        static func json(_ string: String, headers: [String: String] = [:]) -> Response {
            Response(headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a }, body: Data(string.utf8))
        }
        static let notFound = Response(status: 404)
        /// Sends nothing and never finishes, like a server that accepted the connection and doesn't answer.
        static let silent = Response(status: 0)
    }

    typealias Handler = @Sendable (URLRequest) -> Response?

    private static let handlers = Mutex<[String: Handler]>([:])
    private static let headerName = "X-Stub-Route"

    /// A session whose requests are answered by `handler`. Returning nil fails the request as offline.
    static func session(_ handler: @escaping Handler) -> URLSession {
        let route = UUID().uuidString
        handlers.withLock { $0[route] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [headerName: route]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let route = request.value(forHTTPHeaderField: Self.headerName),
              let handler = Self.handlers.withLock({ $0[route] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        guard let response = handler(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if response.status == Response.silent.status { return }
        let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)
        // Redirects go through the session's redirect handling (and its task delegate), like real ones.
        if let http, (300..<400).contains(response.status), let location = response.headers["Location"],
           let target = URL(string: location, relativeTo: url)?.absoluteURL {
            var redirected = request
            redirected.url = target
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: http)
        }
        if let http { client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: response.body)
        if response.stalls { return }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
