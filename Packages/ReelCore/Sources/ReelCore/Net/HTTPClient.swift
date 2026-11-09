import Foundation

public struct HTTPResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data
    public init(status: Int, headers: [String: String] = [:], body: Data) {
        self.status = status; self.headers = headers; self.body = body
    }
    /// Case-insensitive header lookup.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
    public var isSuccess: Bool { (200..<300).contains(status) }
}

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// Real network client. Non-2xx statuses are returned, not thrown; only transport errors throw.
public struct URLSessionHTTPClient: HTTPClient {
    public static let userAgent = "Reel/0.1 (tvOS)"
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session { self.session = session; return }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        self.session = URLSession(configuration: config)
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        var request = request
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if request.timeoutInterval > 20 { request.timeoutInterval = 20 }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        var headers: [String: String] = [:]
        for (k, v) in http?.allHeaderFields ?? [:] { headers["\(k)"] = "\(v)" }
        return HTTPResponse(status: http?.statusCode ?? 0, headers: headers, body: data)
    }
}

/// Waits out HTTP 429 using Retry-After (default 5 s), up to 3 retries, never longer than maxWait per wait.
public struct RateLimitedClient: HTTPClient {
    let base: HTTPClient
    let maxWait: TimeInterval
    let sleep: @Sendable (TimeInterval) async throws -> Void
    let onLongWait: (@Sendable (TimeInterval) -> Void)?

    public init(base: HTTPClient, maxWait: TimeInterval = 120,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                onLongWait: (@Sendable (TimeInterval) -> Void)? = nil) {
        self.base = base; self.maxWait = maxWait; self.sleep = sleep; self.onLongWait = onLongWait
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        var retries = 0
        while true {
            let response = try await base.send(request)
            guard response.status == 429, retries < 3 else { return response }
            let wait = response.header("Retry-After").flatMap(TimeInterval.init) ?? 5
            guard wait <= maxWait else { return response }
            if wait > 10 { onLongWait?(wait) }
            try await sleep(wait)
            retries += 1
        }
    }
}
