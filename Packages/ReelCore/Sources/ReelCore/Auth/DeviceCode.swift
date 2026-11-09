import Foundation

public struct DeviceCodePrompt: Sendable, Equatable {
    public let userCode: String
    public let verificationURL: URL
    public let directURL: URL?
    public let expiresIn: TimeInterval
    public let interval: TimeInterval
    public init(userCode: String, verificationURL: URL, directURL: URL?, expiresIn: TimeInterval, interval: TimeInterval) {
        self.userCode = userCode; self.verificationURL = verificationURL; self.directURL = directURL
        self.expiresIn = expiresIn; self.interval = interval
    }
}

public struct TokenSet: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var clientID: String?
    public var clientSecret: String?
}

public enum AuthError: Error, Equatable { case signedOut, expired, denied }

func formBody(_ fields: [(String, String)]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
        .joined(separator: "&").utf8)
}

func formRequest(_ url: URL, _ fields: [(String, String)], method: String = "POST") -> URLRequest {
    var r = URLRequest(url: url)
    r.httpMethod = method
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.httpBody = formBody(fields)
    return r
}

func jsonObject(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
