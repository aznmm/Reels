import Foundation

/// P5: which episode Play Next starts.
public enum NextEpisode {
    /// The next episode in the season, else episode 1 of the next season that has episodes. None after specials.
    public static func after(season: Int, episode: Int, seasons: [SeasonSummary]) -> EpisodeKey? {
        guard season > 0, let current = seasons.first(where: { $0.number == season }) else { return nil }
        if episode < current.episodeCount { return EpisodeKey(season: season, episode: episode + 1) }
        let later = seasons.filter { $0.number > season && $0.episodeCount > 0 }.min { $0.number < $1.number }
        return later.map { EpisodeKey(season: $0.number, episode: 1) }
    }
}
