import Foundation

struct PodcastShow: Identifiable, Hashable {
  let id: String
  let name: String
  /// The publisher
  let by: String
  let art: URL?
}

struct Episode: Identifiable, Hashable {
  let video: Video
  var date = ""
  var id: String { video.id }
}

struct ShowPage {
  var name = ""
  var by = ""
  var art: URL?
  var episodes: [Episode] = []
  /// Where the next ones are
  var more: String?
}

/// Shows and episodes, from the same catalogue as the songs.
extension Catalog {
  static func podcasts(_ text: String) async throws -> (shows: [PodcastShow], episodes: [Video]) {
    @Sendable func search(_ kind: String) async throws -> [Object] {
      renderers(
        try await catalog("search", fields: ["query": text, "params": "EgWKAQJ\(kind)AWoKEAkQBRAKEAMQBA%3D%3D"], language: ownLanguage),
        "musicResponsiveListItemRenderer")
    }
    async let shows = search("Q")
    async let episodes = search("I")
    var seen = Set<String>()
    let foundShows = try await shows.compactMap { row -> PodcastShow? in
      guard let id = dig(row, "navigationEndpoint", "browseEndpoint", "browseId") as? String, isShow(id),
        let name = words(row, 0).first, seen.insert(id).inserted
      else { return nil }
      return PodcastShow(id: id, name: name, by: words(row, 1).joined(), art: cover(row))
    }
    let foundEpisodes = try await episodes.compactMap { row -> Video? in
      guard let id = dig(row, "playlistItemData", "videoId") as? String, isVideo(id),
        let title = words(row, 0).first, seen.insert(id).inserted
      else { return nil }
      return Video(id: id, title: title, artist: words(row, 1).last ?? "Podcast", art: cover(row), length: "", podcast: true)
    }
    return (foundShows, foundEpisodes)
  }

  /// A show with its episodes, newest first.
  static func show(_ id: String, named: String = "", more: String? = nil) async throws -> ShowPage {
    guard isShow(id) else { throw HomeError("Unknown show.") }
    let page = more?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    let root = try await catalog(
      page.map { "browse?ctoken=\($0)&continuation=\($0)&type=next" } ?? "browse",
      fields: page == nil ? ["browseId": id] : [:], language: ownLanguage, query: page != nil)
    let head = renderers(root, "musicResponsiveHeaderRenderer").first
    let name = head.flatMap { runs($0["title"]).first } ?? named
    var seen = Set<String>()
    let episodes = renderers(root, "musicMultiRowListItemRenderer").compactMap { row -> Episode? in
      guard let video = dig(row, "onTap", "watchEndpoint", "videoId") as? String, isVideo(video),
        let title = runs(row["title"]).first, seen.insert(video).inserted
      else { return nil }
      let length = runs(dig(row, "playbackProgress", "musicPlaybackProgressRenderer", "durationText")).last
      return Episode(
        video: Video(id: video, title: title, artist: name, art: cover(row), length: clock(length ?? ""), podcast: true),
        date: runs(row["subtitle"]).last ?? "")
    }
    // The shelf that holds the episodes says where the next are. Others on the page have their own.
    let shelves = renderers(root, "musicShelfRenderer") + renderers(root, "musicShelfContinuation")
    let shelf = shelves.first { !renderers($0["contents"] as Any, "musicMultiRowListItemRenderer").isEmpty }
    let next = renderers((shelf as Any?) ?? root, "nextContinuationData").first?["continuation"] as? String
    return ShowPage(
      name: name, by: head.map { runs($0["straplineTextOne"]).joined() } ?? "", art: head.flatMap(cover),
      episodes: episodes, more: episodes.isEmpty ? nil : next)
  }

  /// "1 hr 3 min" as "1:03:00", in whatever language it comes. The number that is neither hours nor seconds is minutes.
  static func clock(_ text: String) -> String {
    let text = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "שעתיים", with: "2 שע")
    let pair = try! NSRegularExpression(pattern: #"([0-9]+)\s*([^0-9\s]*)"#)
    func unit(_ value: String, _ pattern: String) -> Bool {
      value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    var h = 0, m = 0, s = 0
    for match in pair.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      guard let a = Range(match.range(at: 1), in: text), let b = Range(match.range(at: 2), in: text),
        let number = Int(text[a])
      else { continue }
      let word = String(text[b])
      if unit(word, "^(h|or|st|u|t|g(?!iâ)|sa|ó|ч|г|ώ|時|时|小|시|ช|घं|س|שע)") {
        h = number
      } else if unit(word, "^(s|mp|giâ|с|δ|秒|초|วิ|से|ث|שנ)") {
        s = number
      } else {
        m = number
      }
    }
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return m > 0 || s > 0 ? String(format: "%d:%02d", m, s) : ""
  }

  // MARK: Reading the answers

  private static func isShow(_ id: String) -> Bool { id.range(of: #"^MPSP[A-Za-z0-9_-]{8,80}$"#, options: .regularExpression) != nil }
  private static func isVideo(_ id: String) -> Bool { id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil }
  private static func dig(_ node: Any?, _ path: String...) -> Any? {
    path.reduce(node) { ($0 as? Object)?[$1] }
  }
  /// Every renderer called `name`, in the order of the lists that hold them.
  private static func renderers(_ node: Any, _ name: String) -> [Object] {
    if let array = node as? [Any] { return array.flatMap { renderers($0, name) } }
    guard let object = node as? Object else { return [] }
    if let found = object[name] as? Object { return [found] }
    return object.values.flatMap { renderers($0, name) }
  }
  private static func runs(_ text: Any?) -> [String] {
    ((text as? Object)?["runs"] as? [Object])?.compactMap { $0["text"] as? String }.filter { !$0.isEmpty } ?? []
  }
  private static func words(_ row: Object, _ column: Int) -> [String] {
    guard let columns = row["flexColumns"] as? [Object], columns.indices.contains(column) else { return [] }
    return runs(dig(columns[column], "musicResponsiveListItemFlexColumnRenderer", "text"))
  }
  private static func cover(_ row: Object) -> URL? {
    let images = dig(row, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails") as? [Object]
    return (images?.last?["url"] as? String).flatMap(URL.init(string:))
  }
}

/// Where episodes were left, by video id. At most 200, the newest kept.
struct EpisodePlaces {
  var store = UserDefaults.standard
  private static let key = "episodePlaces"
  private struct Place: Codable { let id: String; let at: Int }
  private var all: [Place] {
    store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
  }
  func place(_ id: String) -> Double? { all.first { $0.id == id }.map { Double($0.at) } }
  /// Keeps it when over 30 s in and before 95 %, and forgets it otherwise.
  func note(_ id: String, at: Double, of duration: Double) {
    var list = all.filter { $0.id != id }
    if at > 30 && duration > 0 && at < duration * 0.95 { list.append(Place(id: id, at: Int(at))) }
    if let data = try? JSONEncoder().encode(Array(list.suffix(200))) { store.set(data, forKey: Self.key) }
  }
  func forget(_ id: String) { note(id, at: 0, of: 0) }
}
