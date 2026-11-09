import Foundation

/// P5: which episode Play Next starts.
public enum NextEpisode {
    /// The next episode in the season, else episode 1 of the next season that has episodes. None after specials.
    /// `lastAired` (TMDb last_episode_to_air) stops it at announced episodes that aren't out yet.
    public static func after(season: Int, episode: Int, seasons: [SeasonSummary], lastAired: EpisodeKey? = nil) -> EpisodeKey? {
        guard season > 0, let current = seasons.first(where: { $0.number == season }) else { return nil }
        let next: EpisodeKey?
        if episode < current.episodeCount { next = EpisodeKey(season: season, episode: episode + 1) }
        else {
            let later = seasons.filter { $0.number > season && $0.episodeCount > 0 }.min { $0.number < $1.number }
            next = later.map { EpisodeKey(season: $0.number, episode: 1) }
        }
        if let n = next, let last = lastAired, (n.season, n.episode) > (last.season, last.episode) { return nil }
        return next
    }
}
