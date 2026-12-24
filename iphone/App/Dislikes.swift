import Foundation

// Nothing of the interface here: the checks compile these on their own.

/// What this person doesn't want to hear, and how much. One dislike takes the song away and makes similar ones
/// rarer. More of them, for songs of one artist or of one kind, take that artist or kind away. Songs skipped early
/// count a little, and what the person likes and listens to counts against it. It stays on this device.
struct Dislikes: Codable, Equatable {
  struct Song: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let at: Double
    /// Artist, and title with artist, to compare by
    let by: String
    let name: String
    /// What YouTube plays after it: songs and artists of its kind
    var kin: Set<String> = []
    var kinArtists: Set<String> = []
  }
  struct Skip: Codable, Equatable {
    let id: String
    let artist: String
    let at: Double
  }
  private(set) var songs: [Song] = []
  private(set) var skips: [Skip] = []
  /// Artists turned off by hand: how to compare them, and their name
  private(set) var artists: [String: String] = [:]
  /// How much each artist is liked, from favourites, plays and playlists
  var love: [String: Double] = [:]

  /// From this weight on, a song is never suggested.
  static let never = 2.0
  private static let key = "music.dislikes.v1"

  static func load(_ defaults: UserDefaults = .standard) -> Dislikes {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Dislikes.self, from: $0) } ?? Dislikes()
  }
  func store(_ defaults: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
  }

  var empty: Bool { songs.isEmpty && artists.isEmpty }
  func contains(_ id: String) -> Bool { songs.contains { $0.id == id } }

  private static func print(_ title: String, _ artist: String) -> String {
    RadioMix.normal(title) + "|" + RadioMix.normal(artist)
  }

  mutating func add(_ song: Track, at: Date = Date()) {
    songs.removeAll { $0.id == song.id }
    songs.insert(
      Song(
        id: song.id, title: song.title, artist: song.artist, at: at.timeIntervalSince1970,
        by: RadioMix.normal(song.artist), name: Self.print(song.title, song.artist)), at: 0)
    songs = Array(songs.prefix(400))
    skips.removeAll { $0.id == song.id }
  }
  /// The songs that YouTube finds similar to a disliked one.
  mutating func learn(_ id: String, kin videos: [Video]) {
    guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
    songs[i].kin = Set(videos.prefix(25).map { "yt-" + $0.id })
    songs[i].kinArtists = Set(videos.prefix(25).map { RadioMix.normal($0.artist) }).subtracting([songs[i].by, ""])
  }
  mutating func remove(_ id: String) { songs.removeAll { $0.id == id } }

  mutating func turnOff(_ artist: String) {
    let key = RadioMix.normal(artist)
    if !key.isEmpty { artists[key] = artist }
  }
  mutating func turnOn(_ artist: String) { artists[RadioMix.normal(artist)] = nil }

  mutating func skipped(_ song: Track, at: Date = Date()) {
    guard !song.episode else { return }
    skips.insert(Skip(id: song.id, artist: RadioMix.normal(song.artist), at: at.timeIntervalSince1970), at: 0)
    skips = Array(skips.prefix(300))
  }

  /// How unwelcome a song is: 0 is fine, `never` and more is not suggested at all.
  func weight(_ id: String, title: String, artist: String, now: Date = Date()) -> Double {
    if songs.isEmpty && artists.isEmpty && skips.isEmpty { return 0 }
    let by = RadioMix.normal(artist)
    if artists[by] != nil { return .infinity }
    let name = Self.print(title, artist)
    var sum = 0.0
    for song in songs {
      if song.id == id || song.name == name { return .infinity }
      if !by.isEmpty && song.by == by {
        sum += 1
      } else if song.kin.contains(id) {
        sum += 0.7
      } else if song.kinArtists.contains(by) {
        sum += 0.5
      }
    }
    // A month later a skip counts half. Skips alone make an artist rarer, but don't take it away.
    var passed = 0.0
    for skip in skips where skip.id == id || skip.artist == by {
      let days = max(0, now.timeIntervalSince1970 - skip.at) / 86400
      passed += (skip.id == id ? 0.5 : 0.2) * pow(0.5, days / 30)
    }
    sum += min(1.2, passed)
    guard sum > 0 else { return 0 }
    return max(0, sum - min(2.5, 0.3 * (love[by] ?? 0)))
  }
  func weight(_ video: Video) -> Double { weight("yt-" + video.id, title: video.title, artist: video.artist) }
  func weight(_ song: Track) -> Double { weight(song.id, title: song.title, artist: song.artist) }
  func never(_ video: Video) -> Bool { weight(video) >= Self.never }
  func never(_ song: Track) -> Bool { weight(song) >= Self.never }
}
