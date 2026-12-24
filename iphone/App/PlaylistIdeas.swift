import Foundation

// Nothing of the interface here: the checks compile these on their own.

/// What helps while a playlist is made.
enum PlaylistIdeas {
  enum Source: Equatable {
    /// Stations of the last three chosen
    case stations([Track])
    /// The person's own songs that match the name, then a search for it
    case name(String)
    /// The songs liked most
    case liked
  }

  static func source(chosen: [Track], name: String) -> Source {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !chosen.isEmpty { return .stations(Array(chosen.suffix(3))) }
    return name.count >= 3 ? .name(name) : .liked
  }

  /// The name an empty field takes.
  static func proposal(_ chosen: [Track], hour: Int) -> String {
    guard !chosen.isEmpty else {
      return ["Morning mix", "Afternoon mix", "Evening mix", "Night mix"][Taste.part(hour)]
    }
    var counts: [String: (name: String, count: Int, first: Int)] = [:]
    for (i, song) in chosen.enumerated() {
      let key = RadioMix.normal(song.artist)
      counts[key] = (counts[key]?.name ?? song.artist, (counts[key]?.count ?? 0) + 1, counts[key]?.first ?? i)
    }
    // The most frequent, and of equals the one chosen first
    let most = counts.values.max { $0.count != $1.count ? $0.count < $1.count : $0.first > $1.first }!.name
    let name = counts.count == 1 ? most : most + " and more"
    return String(name.prefix(80))
  }

  static func matching(_ songs: [Track], name: String) -> [Track] {
    songs.filter { ($0.title + " " + $0.artist).localizedStandardContains(name) }
  }

  /// Never a chosen or hidden song, each once.
  static func pick(_ pool: [Track], chosen: [Track], hidden: Set<String>, count: Int = 12) -> [Track] {
    var seen = Set(chosen.map(\.id)).union(hidden)
    var picked: [Track] = []
    for song in pool where picked.count < count {
      if !song.episode && seen.insert(song.id).inserted { picked.append(song) }
    }
    return picked
  }
}
