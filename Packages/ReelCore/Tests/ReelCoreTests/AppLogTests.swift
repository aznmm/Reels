import Foundation
import Testing
@testable import ReelCore

@Test func redactsSecrets() {
    let raw = #"Authorization: Bearer abc123 {"access_token":"t1","refresh_token":"r1","client_secret":"s1","code":"c1"}"#
    let out = AppLog.redact(raw)
    #expect(!out.contains("abc123") && !out.contains("t1\"") && !out.contains("r1") && !out.contains("s1") && !out.contains("c1\""))
    #expect(out.contains("Authorization: Bearer <redacted>"))
}

@Test func redactsFormFields() {
    let out = AppLog.redact("client_id=u1&client_secret=s9&code=abc&grant_type=x")
    #expect(!out.contains("s9") && !out.contains("code=abc"))
    #expect(out.contains("client_id=u1"))
}

@Test func rotatesAtMaxBytes() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let log = AppLog(fileURL: dir.appending(path: "reel.log"), maxBytes: 200)
    for i in 0..<20 { log.info("line \(i) padding padding padding") }
    log.flush()
    #expect(FileManager.default.fileExists(atPath: dir.appending(path: "reel.old.log").path))
    #expect(try Data(contentsOf: dir.appending(path: "reel.log")).count <= 260)
}
