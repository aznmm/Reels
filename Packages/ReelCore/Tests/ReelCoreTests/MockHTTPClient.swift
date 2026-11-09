import Foundation
import Testing
@testable import ReelCore

/// Queue of stubs; each request takes the first matching stub. Records every request.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    struct Stub { let match: @Sendable (URLRequest) -> Bool; let result: Result<HTTPResponse, Error> }
    private let lock = NSLock()
    private var stubs: [Stub] = []
    private var _requests: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { _requests } }

    func on(_ match: @escaping @Sendable (URLRequest) -> Bool, status: Int = 200, json: String, headers: [String: String] = [:]) {
        lock.withLock { stubs.append(Stub(match: match, result: .success(HTTPResponse(status: status, headers: headers, body: Data(json.utf8))))) }
    }
    func on(_ match: @escaping @Sendable (URLRequest) -> Bool, error: Error) {
        lock.withLock { stubs.append(Stub(match: match, result: .failure(error))) }
    }
    /// Convenience matcher: URL contains every fragment, and the method matches when given.
    static func path(_ fragment: String, method: String? = nil) -> @Sendable (URLRequest) -> Bool {
        { req in (req.url?.absoluteString.contains(fragment) ?? false) && (method == nil || req.httpMethod == method) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let stub: Stub? = lock.withLock {
            _requests.append(request)
            guard let i = stubs.firstIndex(where: { $0.match(request) }) else { return nil }
            return stubs.remove(at: i)
        }
        guard let stub else {
            Issue.record("Unmatched request: \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "nil")")
            throw URLError(.badURL)
        }
        return try stub.result.get()
    }
}

func bodyString(_ r: URLRequest) -> String { r.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }
func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}
func fixtureString(_ name: String) throws -> String { String(decoding: try fixture(name), as: UTF8.self) }
