import Foundation

/// The online version of a song that only the home has, for when the home is out of reach.
// Nothing of the interface here: the checks compile this on its own.
enum StandIn {
  /// Another recording, even under the same name
  private static let versions: Set<String> = [
    "live", "remix", "acoustic", "instrumental", "karaoke", "cover", "slowed", "sped", "nightcore", "demo", "edit",
  ]
  private static let fillers: Set<String> = ["feat", "ft", "featuring", "with", "the", "a", "and", "e", "official", "video", "audio", "prod", "by"]

  private static func words(_ text: String) -> Set<String> {
    let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
      .replacingOccurrences(of: #"['’]"#, with: "", options: .regularExpression)
    return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
  }
  /// The title without what stands in brackets or after "feat."
  private static func core(_ title: String) -> Set<String> {
    let short = title.replacingOccurrences(
      of: #"\s*[\(\[].*?[\)\]]|\s+(feat|ft)\.?\s.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
    let found = words(short).subtracting(fillers)
    return found.isEmpty ? words(title) : found
  }
  private static func artist(_ song: Track) -> String { song.artist == "Unknown artist" ? "" : song.artist }

  static func query(_ song: Track) -> String { (song.title + " " + artist(song)).trimmingCharacters(in: .whitespaces) }

  /// The first result that is this recording: title, artist and length have to agree.
  static func pick(_ song: Track, from results: [Video]) -> Video? {
    let mine = words(song.title + " " + artist(song))
    return results.first { video in
      let theirs = words(video.title + " " + video.artist)
      guard core(song.title).isSubset(of: theirs), core(video.title).isSubset(of: mine),
        words(song.title).intersection(versions) == words(video.title).intersection(versions)
      else { return false }
      let known = !words(video.artist).subtracting(fillers).isDisjoint(with: mine)
      guard known || artist(song).isEmpty else { return false }
      guard song.seconds > 0, video.seconds > 0 else { return known }
      return abs(song.seconds - video.seconds) <= (known ? 12 : 3)
    }
  }
}
