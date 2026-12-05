import Foundation
import os

/// Recorded HTTP request captured by `StubURLProtocol`, including decoded body bytes.
public struct RecordedHTTPRequest: Sendable {
    public let url: URL?
    public let method: String?
    public let headers: [String: String]
    public let body: Data?

    public func jsonObject() throws -> [String: Any]? {
        guard let body else { return nil }
        return try JSONSerialization.jsonObject(with: body) as? [String: Any]
    }
}

/// Seam 2 test double: thread-safe `URLProtocol` intercepting `URLSession` traffic without live networking.
/// Tag test suites using `StubURLProtocol` with `@Suite(.serialized)` under Swift Testing.
public final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    public typealias Handler = @Sendable (RecordedHTTPRequest) throws -> (HTTPURLResponse, Data)

    private struct State {
        var handler: Handler?
        var recordedRequests: [RecordedHTTPRequest] = []
    }

    private static let lock = OSAllocatedUnfairLock(initialState: State())

    public static func reset() {
        lock.withLock { state in
            state.handler = nil
            state.recordedRequests = []
        }
    }

    public static func setHandler(_ handler: @escaping Handler) {
        lock.withLock { state in
            state.handler = handler
            state.recordedRequests = []
        }
    }

    public static var recordedRequests: [RecordedHTTPRequest] {
        lock.withLock { $0.recordedRequests }
    }

    public static func makeSession(timeout: TimeInterval = 6.0) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.timeoutIntervalForRequest = timeout
        return URLSession(configuration: config)
    }

    public static func makeJSONResponse(
        url: URL,
        statusCode: Int = 200,
        body: String
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json; charset=utf-8"]
        )!
        return (response, Data(body.utf8))
    }

    public override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    public override func startLoading() {
        let recorded = RecordedHTTPRequest(
            url: request.url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.readBody(from: request)
        )

        let handler: Handler? = Self.lock.withLock { state in
            state.recordedRequests.append(recorded)
            return state.handler
        }

        guard let handler else {
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.badServerResponse)
            )
            return
        }

        do {
            let (response, data) = try handler(recorded)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    public override func stopLoading() {}

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read < 0 { break }
            if read == 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}
