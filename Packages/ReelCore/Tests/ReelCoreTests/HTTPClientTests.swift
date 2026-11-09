import Foundation
import Testing
@testable import ReelCore

actor SleepRecorder { var waits: [TimeInterval] = []; func add(_ t: TimeInterval) { waits.append(t) } }
final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

struct HTTPClientTests {
    let req = URLRequest(url: URL(string: "https://example.com/x")!)

    @Test func retriesAfter429UsingRetryAfter() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("x"), status: 429, json: "", headers: ["Retry-After": "2"])
        mock.on(MockHTTPClient.path("x"), json: "{}")
        let rec = SleepRecorder()
        let client = RateLimitedClient(base: mock, sleep: { await rec.add($0) })
        let r = try await client.send(req)
        #expect(r.status == 200)
        #expect(await rec.waits == [2])
    }

    @Test func givesUpWhenWaitExceedsMax() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("x"), status: 429, json: "", headers: ["Retry-After": "500"])
        let rec = SleepRecorder()
        let client = RateLimitedClient(base: mock, maxWait: 120, sleep: { await rec.add($0) })
        let r = try await client.send(req)
        #expect(r.status == 429)
        #expect(await rec.waits.isEmpty)
    }

    @Test func reportsLongWait() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("x"), status: 429, json: "", headers: ["retry-after": "15"])
        mock.on(MockHTTPClient.path("x"), json: "{}")
        let seen = Box<[TimeInterval]>([])
        let client = RateLimitedClient(base: mock, sleep: { _ in }, onLongWait: { seen.value.append($0) })
        _ = try await client.send(req)
        #expect(seen.value == [15])
    }
}
