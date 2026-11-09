import Foundation

public enum MediaRef: Sendable, Hashable, Codable {
    case movie(tmdb: Int, imdb: String)
    case episode(showTmdb: Int, showImdb: String, season: Int, episode: Int)

    public var logName: String {
        switch self {
        case let .movie(tmdb, imdb): "movie \(imdb) (tmdb \(tmdb))"
        case let .episode(_, imdb, s, e): "\(imdb) S\(String(format: "%02d", s))E\(String(format: "%02d", e))"
        }
    }
    /// Stable key for local storage.
    public var key: String {
        switch self {
        case let .movie(tmdb, _): "m\(tmdb)"
        case let .episode(show, _, s, e): "e\(show):\(s):\(e)"
        }
    }
}
