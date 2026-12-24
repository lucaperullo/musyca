import Foundation

// Nothing of the interface here: the checks compile these on their own.
struct Track: Identifiable, Codable, Hashable {
  let key: String
  var remote: String?
  var title: String
  var artist: String
  let ext: String
  var seconds: Double
  var original: String?
  var pending: Bool?
  var video: Video?
  static func online(_ v: Video) -> Track {
    Track(
      key: "yt-" + v.id, title: v.title, artist: v.artist, ext: "stream", seconds: v.seconds,
      video: v)
  }
  var id: String { key }
  var episode: Bool { video?.podcast == true }
  var name: String { original ?? "\(artist) - \(title).\(ext)" }
  static let directory = URL.applicationSupportDirectory.appendingPathComponent(
    "Music", isDirectory: true)
  var url: URL { Self.directory.appendingPathComponent(key).appendingPathExtension(ext) }
  var tripURL: URL { Self.directory.appendingPathComponent(key + ".trip.m4a") }
  var travelCopy: Bool { FileManager.default.fileExists(atPath: tripURL.path) }
  var playbackURL: URL { travelCopy ? tripURL : url }
  var saved: Bool { travelCopy || (video == nil && FileManager.default.fileExists(atPath: url.path)) }
  var artworkFile: URL { Self.directory.appendingPathComponent(key + ".jpg") }
  var lyrics: URL { Self.directory.appendingPathComponent(key + ".json") }
}

struct Playlist: Codable, Identifiable, Equatable {
  var id = UUID()
  var name: String
  var detail = ""
  var tracks: [Track] = []
  var picks: [String] = []

  var duration: String {
    let mins = Int(tracks.reduce(0.0) { $0 + $1.seconds } / 60)
    return mins > 59 ? "\(mins/60)h \(mins%60)m" : "\(mins) min"
  }
  var countText: String { tracks.count == 1 ? "1 song" : "\(tracks.count) songs" }
  var seeds: [Track] { tracks.filter { !picks.contains($0.id) } }
  mutating func add(_ songs: [Track]) {
    var ids = Set(tracks.map(\.id))
    tracks.append(contentsOf: songs.filter { ids.insert($0.id).inserted })
  }
}

/// The playlists as they are kept, with what the home hasn't had yet.
struct Shelf: Codable {
  var listener = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
    .lowercased()
  var lists: [Playlist] = []
  var dirty: Set<UUID> = []
  var deleted: Set<UUID> = []

  /// A home that wasn't paired gets every list, and none of the old deletions.
  mutating func forNewHome() {
    dirty = Set(lists.map(\.id))
    deleted = []
  }
}

struct HeartEdit: Codable {
  let id: UUID
  let song: Track
  let liked: Bool
}

// Keep the optimistic state and its unsent edits in the same atomic file.
struct SavedHearts: Codable {
  var songs: [Track] = []
  var version: Int64 = -1
  var aliases: [String:String]?
  var pending: [HeartEdit] = []

  /// The next home is sent all of them again.
  mutating func neverSynced() {
    version = -1
    aliases = nil
  }
}

extension Track {
  /// Without its home, only what is saved here stays, as a file of this device.
  static func withoutHome(_ list: [Track]) -> [Track] {
    list.compactMap { song in
      guard song.remote != nil else { return song }
      guard song.saved else { return nil }
      var local = song
      local.remote = nil
      return local
    }
  }
}
