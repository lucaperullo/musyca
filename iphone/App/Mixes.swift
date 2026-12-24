import Foundation

// Nothing of the interface here: the checks compile these on their own.

/// A playlist the app made from what this person likes.
struct Mix: Codable, Identifiable, Equatable {
  let id: String
  var name: String
  var why: String
  /// Seconds since 1970
  var made: Double
  var tracks: [Track]
}

/// What the app knows about what this person likes.
struct Taste {
  /// Every known song that is music, not hidden and of a song's length
  let songs: [String: Track]
  let favourites: Set<String>
  let affinity: [String: Double]
  let plays: [String: [Play]]
  let now: Date
  var calendar: Calendar
  let hidden: Set<String>
  /// Names and ids of everything the person has, also what never goes into a mix
  let known: [Track]

  static let lengths = 40.0...1200.0

  init(
    favourites: [Track], plays history: [Play], own: [Track], library: [Track], hidden: Set<String>,
    now: Date = Date(), calendar: Calendar = .current
  ) {
    var all: [String: Track] = [:]
    for song in history.compactMap(\.song) + own + favourites + library { all[song.id] = song }
    known = Array(all.values)
    // A file may not say how long it is.
    songs = all.filter { id, song in
      !song.episode && !hidden.contains(id) && (song.seconds == 0 || Taste.lengths.contains(song.seconds))
    }
    self.favourites = Set(favourites.map(\.id))
    self.hidden = hidden
    self.now = now
    self.calendar = calendar
    plays = Dictionary(grouping: history, by: \.key)
    let owned = Set(own.map(\.id))
    var points: [String: Double] = [:]
    for id in songs.keys {
      var value = self.favourites.contains(id) ? 3.0 : 0
      for play in plays[id] ?? [] {
        let days = max(0, now.timeIntervalSince1970 - play.at) / 86400
        value += (play.done ? 1.2 : 0.6) * exp(-days / 21)
      }
      if owned.contains(id) { value += 0.7 }
      if value > 0 { points[id] = value }
    }
    affinity = points
  }

  /// Nobody without a single favourite or play sees any mix.
  var empty: Bool { favourites.isEmpty && plays.isEmpty }

  /// The songs liked most, best first.
  var top: [Track] {
    affinity.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.compactMap { songs[$0.key] }
  }

  /// Artists by the sum over their songs, each at most 4.
  var artists: [(name: String, points: Double, songs: [Track])] {
    var sums: [String: (name: String, points: Double, songs: [Track])] = [:]
    for song in top {
      let key = RadioMix.normal(song.artist)
      guard !key.isEmpty, key != RadioMix.normal("Unknown artist") else { continue }
      var entry = sums[key] ?? (song.artist, 0, [])
      entry.points += min(4, affinity[song.id] ?? 0)
      entry.songs.append(song)
      sums[key] = entry
    }
    return sums.values.sorted { $0.points != $1.points ? $0.points > $1.points : $0.name < $1.name }
  }

  static func part(_ hour: Int) -> Int { (5..<11).contains(hour) ? 0 : (11..<17).contains(hour) ? 1 : (17..<23).contains(hour) ? 2 : 3 }
  static let parts = ["mornings", "afternoons", "evenings", "nights"]
  func part(at time: Double) -> Int { Taste.part(calendar.component(.hour, from: Date(timeIntervalSince1970: time))) }
}

/// What is kept between starts: the mixes, and today's stations and how many were asked for.
struct MixBook: Codable {
  var mixes: [Mix] = []
  /// The local date they were made on
  var made = ""
  var day = ""
  var asked = 0
  var stations: [String: [Video]] = [:]
}

/// Makes the mixes. It asks for at most 12 stations a day, three at a time: 2 songs per artist, 4 for
/// the new ones, 2 for the time of day, and each song only once.
struct MixMaker {
  static let limit = 12
  static let most = 7
  let taste: Taste
  var book: MixBook
  var station: @Sendable (Video) async throws -> [Video] = { try await Catalog.neighbours(of: $0) }
  var search: @Sendable (String) async throws -> [Video] = { try await Catalog.find($0) }
  var model = DiscoveryTaste()
  /// YouTube couldn't be reached
  private(set) var failed = false
  private var resolved: [String: Video] = [:]

  init(taste: Taste, book: MixBook) {
    self.taste = taste
    self.book = book
    newDay()
  }

  static func day(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  private var today: String { Self.day(taste.now, taste.calendar) }
  private var spent: Bool { book.asked >= Self.limit }

  private mutating func newDay() {
    guard book.day != today else { return }
    book.day = today
    book.asked = 0
    book.stations = [:]
  }

  /// The stations of these songs, from today's or asked for now.
  private mutating func gather(_ seeds: [Video]) async -> [(Video, [Video])] {
    var wanted: [Video] = []
    for seed in seeds where book.stations[seed.id] == nil && !wanted.contains(where: { $0.id == seed.id }) {
      wanted.append(seed)
    }
    wanted = failed ? [] : Array(wanted.prefix(max(0, Self.limit - book.asked)))
    let ask = station
    while !wanted.isEmpty && !failed {
      let some = Array(wanted.prefix(3))
      wanted.removeFirst(some.count)
      book.asked += some.count
      let answers = await withTaskGroup(of: (String, [Video]?).self) { group in
        for seed in some { group.addTask { (seed.id, try? await ask(seed)) } }
        var results: [(String, [Video]?)] = []
        for await row in group { results.append(row) }
        return results
      }
      // An answer without songs counts too: that song isn't asked for again.
      for (id, items) in answers { if let items { book.stations[id] = items } }
      if answers.allSatisfy({ $0.1 == nil }) { failed = true }
    }
    return seeds.compactMap { seed in book.stations[seed.id].flatMap { $0.isEmpty ? nil : (seed, $0) } }
  }

  /// A song that is only a file is known by its first search result.
  private mutating func video(_ song: Track) async -> Video? {
    if let video = song.video { return video }
    if let video = resolved[song.id] { return video }
    guard !failed else { return nil }
    let found = try? await search(song.title + " " + song.artist)
    if let first = found?.first { resolved[song.id] = first }
    return found?.first
  }

  private mutating func seeds(_ songs: [Track], _ count: Int) async -> [Video] {
    var seeds: [Video] = []
    for song in songs where seeds.count < count {
      if let video = await video(song) { seeds.append(video) }
    }
    return seeds
  }

  private func fingerprint(_ title: String, _ artist: String) -> String {
    RadioMix.normal(title) + "|" + RadioMix.normal(artist)
  }

  private func mix(_ id: String, _ name: String, _ why: String, _ tracks: [Track]) -> Mix {
    Mix(id: id, name: name, why: why, made: taste.now.timeIntervalSince1970, tracks: tracks)
  }

  /// Opens with a known song, then one known to two new. No artist twice in a row where it can be helped.
  static func arrange(known: [Track], new: [Track]) -> [Track] {
    var old = known, fresh = new
    var out: [Track] = []
    while !old.isEmpty || !fresh.isEmpty {
      let wantsKnown = out.count % 3 == 0
      let by = out.last.map { RadioMix.normal($0.artist) }
      func other(_ list: [Track]) -> Int? { list.firstIndex { RadioMix.normal($0.artist) != by } }
      if wantsKnown, let i = other(old) {
        out.append(old.remove(at: i))
      } else if !wantsKnown, let i = other(fresh) {
        out.append(fresh.remove(at: i))
      } else if let i = other(wantsKnown ? fresh : old) {
        out.append(wantsKnown ? fresh.remove(at: i) : old.remove(at: i))
      } else if wantsKnown ? !old.isEmpty : fresh.isEmpty {
        out.append(old.removeFirst())
      } else {
        out.append(fresh.removeFirst())
      }
    }
    return out
  }

  /// Each mix shows the picture of its first song whose picture no earlier mix uses.
  static func faces(_ lists: [[Track]]) -> [Track?] {
    var used = Set<String>()
    return lists.map { list in
      func picture(_ song: Track) -> String { song.video?.art?.absoluteString ?? song.id }
      let face = list.first { !used.contains(picture($0)) } ?? list.first
      if let face { used.insert(picture(face)) }
      return face
    }
  }

  // MARK: One by one

  private func onRepeat() -> Mix? {
    let since = taste.now.timeIntervalSince1970 - 30 * 86400
    let counted = taste.songs.values.compactMap { song -> (Track, Int, Double)? in
      let recent = (taste.plays[song.id] ?? []).filter { $0.at >= since }
      guard recent.count >= 2 else { return nil }
      return (song, recent.count, recent.map(\.at).max() ?? 0)
    }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 != $1.2 ? $0.2 > $1.2 : $0.0.id < $1.0.id }
    guard counted.count >= 8 else { return nil }
    let songs = Self.arrange(known: counted.prefix(30).map(\.0), new: [])
    return mix("repeat", "On repeat", "What you play most right now", songs)
  }

  /// One third songs the person has that fit, the rest new. At most 5 by the artist, 2 by anyone else.
  private mutating func artist(_ name: String, _ songs: [Track], previous: Set<String>) async -> Mix? {
    let key = RadioMix.normal(name)
    let seeds = await seeds(songs, 2)
    let stations = await gather(seeds)
    guard !stations.isEmpty else { return nil }
    var found: [String: (video: Video, seed: Video, rank: Int, votes: Int)] = [:]
    for (seed, items) in stations {
      var seen = Set<String>()
      for (rank, video) in items.enumerated() {
        let id = "yt-" + video.id
        guard seen.insert(id).inserted else { continue }
        if var entry = found[id] {
          entry.votes += 1
          entry.rank = min(entry.rank, rank)
          found[id] = entry
        } else {
          found[id] = (video, seed, rank, 1)
        }
      }
    }
    let prints = Dictionary(found.map { (fingerprint($0.value.video.title, $0.value.video.artist), $0.key) }, uniquingKeysWith: { a, _ in a })
    let mine = Set(taste.known.map { fingerprint($0.title, $0.artist) })
    let ids = Set(taste.known.map(\.id))

    var have: [(Track, Double)] = []
    for song in taste.songs.values {
      let place = found[song.id] ?? prints[fingerprint(song.title, song.artist)].flatMap { found[$0] }
      guard place != nil || RadioMix.normal(song.artist) == key else { continue }
      let video = song.video ?? Video(id: song.key, title: song.title, artist: song.artist, art: nil, length: "")
      let value = model.utility(
        video, seed: place?.seed ?? seeds[0], fresh: false, rank: place?.rank ?? 20, votes: place?.votes ?? 1)
        + min(4, taste.affinity[song.id] ?? 0) * 0.25 - (previous.contains(song.id) ? 1 : 0)
      have.append((song, value))
    }
    var new: [(Track, Double)] = []
    for (id, entry) in found {
      let video = entry.video
      guard !ids.contains(id), !taste.hidden.contains(id), Taste.lengths.contains(video.seconds),
        !video.title.isEmpty, !video.artist.isEmpty, !mine.contains(fingerprint(video.title, video.artist)),
        !model.dislikes.never(video)
      else { continue }
      let value = model.utility(
        video, seed: entry.seed, fresh: RadioMix.normal(video.artist) != key, rank: entry.rank, votes: entry.votes)
        - (previous.contains(id) ? 1 : 0)
      new.append((.online(video), value))
    }
    func ordered(_ list: [(Track, Double)]) -> [Track] {
      list.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }.map(\.0)
    }
    var taken: [String: Int] = [:]
    var titles = Set<String>()
    func take(_ list: inout [Track], _ count: Int) -> [Track] {
      var chosen: [Track] = []
      while chosen.count < count && !list.isEmpty {
        let song = list.removeFirst()
        let by = RadioMix.normal(song.artist)
        guard taken[by, default: 0] < (by == key ? 5 : 2), titles.insert(fingerprint(song.title, song.artist)).inserted
        else { continue }
        taken[by, default: 0] += 1
        chosen.append(song)
      }
      return chosen
    }
    var haveLeft = ordered(have), newLeft = ordered(new)
    // It opens with the artist's own best.
    if let best = songs.first, let i = haveLeft.firstIndex(where: { $0.id == best.id }) {
      haveLeft.insert(haveLeft.remove(at: i), at: 0)
    }
    var old = take(&haveLeft, 8)
    let fresh = take(&newLeft, 25 - old.count)
    // With few new ones the known make no more than a third, as long as twelve are left.
    while old.count > max(1, (fresh.count + 1) / 2) && old.count + fresh.count > 12 { old.removeLast() }
    if old.count + fresh.count < 12 { old += take(&haveLeft, 12 - old.count - fresh.count) }
    let tracks = Self.arrange(known: old, new: fresh)
    guard tracks.count >= 12 else { return nil }
    return mix("artist:" + key, name + " and more", "Because you like " + name, tracks)
  }

  /// Discover's ranking, with unknown artists only.
  private mutating func newForYou(previous: Set<String>) async -> Mix? {
    var artists = Set<String>()
    var liked: [Track] = []
    for song in taste.top where artists.insert(RadioMix.normal(song.artist)).inserted { liked.append(song) }
    let four = await seeds(liked, 4)
    var stations = await gather(four)
    // What the day already has costs nothing to rank as well.
    let had = liked.compactMap(\.video).filter { video in !stations.contains { $0.0.id == video.id } }
    stations += had.compactMap { video in book.stations[video.id].map { (video, $0) } }
    guard !stations.isEmpty else { return nil }
    let picks = RadioMix.rank(stations, known: taste.known, hidden: taste.hidden, wider: true, previous: previous)
    let tracks = Self.arrange(known: [], new: picks.prefix(25).map(\.track))
    guard tracks.count >= 12 else { return nil }
    return mix("new", "New for you", "Artists you don’t know yet", tracks)
  }

  private func backToThese() -> Mix? {
    let since = taste.now.timeIntervalSince1970 - 45 * 86400
    let songs = taste.songs.values.filter { song in
      let plays = taste.plays[song.id] ?? []
      guard let last = plays.map(\.at).max(), last < since else { return false }
      return taste.favourites.contains(song.id) || plays.count >= 3
    }
    guard songs.count >= 8 else { return nil }
    // A different handful each day when there are many.
    let ordered = songs.sorted { RadioMix.shuffled($0.id, today) < RadioMix.shuffled($1.id, today) }
    return mix(
      "back", "Back to these", "You liked these and haven’t heard them lately",
      Self.arrange(known: Array(ordered.prefix(25)), new: []))
  }

  private mutating func timeOfDay(previous: Set<String>) async -> Mix? {
    let part = taste.part(at: taste.now.timeIntervalSince1970)
    let counted = taste.songs.values.compactMap { song -> (Track, Int)? in
      let plays = taste.plays[song.id] ?? []
      let then = plays.filter { taste.part(at: $0.at) == part }.count
      return then >= 2 && then * 2 >= plays.count ? (song, then) : nil
    }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
    guard counted.count >= 8 else { return nil }
    let tracks = counted.prefix(25).map(\.0)
    var extra: [Track] = []
    if tracks.count < 25 {
      // With the day's asking done, only what it already has, and nothing is looked up.
      let two = spent ? tracks.compactMap(\.video) : await seeds(tracks, 2)
      let stations = await gather(two)
      var taken: [String: Int] = [:]
      var ids = Set(taste.known.map(\.id)).union(taste.hidden)
      var titles = Set(taste.known.map { fingerprint($0.title, $0.artist) })
      let songs = RadioMix.order(stations, chosen: [], hidden: taste.hidden, model: model)
      for song in songs.filter({ !previous.contains($0.id) }) + songs where tracks.count + extra.count < 25 {
        let by = RadioMix.normal(song.artist)
        guard taken[by, default: 0] < 2, !ids.contains(song.id), titles.insert(fingerprint(song.title, song.artist)).inserted
        else { continue }
        ids.insert(song.id)
        taken[by, default: 0] += 1
        extra.append(song)
      }
    }
    guard tracks.count + extra.count >= 12 else { return nil }
    return mix("time", "Your " + Taste.parts[part], "What you play at this time", Self.arrange(known: tracks, new: extra))
  }

  // MARK: All of them

  /// The mixes for today, at most 7. One that couldn't be made for want of YouTube stays as it was.
  mutating func make() async -> MixBook {
    let old = book.mixes
    let previous = Set(old.flatMap(\.tracks).map(\.id))
    var made: [Mix] = []
    func kept(_ id: String) -> Mix? { failed || spent ? old.first { $0.id == id } : nil }
    if !taste.empty {
      if let mix = onRepeat() { made.append(mix) }
      for artist in taste.artists.filter({ $0.points >= 3 }).prefix(3) {
        let wasSpent = spent
        let next = await self.artist(artist.name, artist.songs, previous: previous)
        let id = "artist:" + RadioMix.normal(artist.name)
        if let mix = next ?? (failed || wasSpent ? old.first { $0.id == id } : nil) { made.append(mix) }
      }
      let new = await newForYou(previous: previous)
      if let mix = new ?? kept("new") { made.append(mix) }
      if let mix = backToThese() { made.append(mix) }
      let time = await timeOfDay(previous: previous)
      if let mix = time ?? (failed ? old.first { $0.id == "time" } : nil) { made.append(mix) }
      // Offline and nothing to say: what there was stays.
      if failed {
        for mix in old where mix.id.hasPrefix("artist:") && !made.contains(where: { $0.id == mix.id }) && made.count < Self.most {
          made.append(mix)
        }
      }
    }
    book.mixes = Array(made.prefix(Self.most))
    if !failed { book.made = today }
    return book
  }

  /// Just this one again, with other songs where there are others.
  mutating func remake(_ id: String) async -> Mix? {
    guard let old = book.mixes.first(where: { $0.id == id }) else { return nil }
    let previous = Set(old.tracks.map(\.id))
    var next: Mix?
    if id == "new" {
      next = await newForYou(previous: previous)
    } else if id == "time" {
      next = await timeOfDay(previous: previous)
    } else if id.hasPrefix("artist:"), let artist = taste.artists.first(where: { "artist:" + RadioMix.normal($0.name) == id }) {
      next = await self.artist(artist.name, artist.songs, previous: previous)
    } else {
      next = id == "repeat" ? onRepeat() : backToThese()
      let shuffled = next?.tracks.shuffled() ?? []
      next?.tracks = Self.arrange(known: shuffled, new: [])
    }
    guard let next, let i = book.mixes.firstIndex(where: { $0.id == id }) else { return nil }
    book.mixes[i] = next
    return next
  }

  /// The time of day has moved on: its mix follows, with what needs no new asking.
  mutating func follow() async -> Bool {
    let name = "Your " + Taste.parts[taste.part(at: taste.now.timeIntervalSince1970)]
    let i = book.mixes.firstIndex { $0.id == "time" }
    guard i.map({ book.mixes[$0].name != name }) ?? true else { return false }
    let asked = book.asked
    book.asked = Self.limit
    let next = await timeOfDay(previous: [])
    book.asked = asked
    if let i {
      if let next { book.mixes[i] = next } else { book.mixes.remove(at: i) }
    } else if let next, book.mixes.count < Self.most {
      book.mixes.append(next)
    } else {
      return false
    }
    return true
  }
}
