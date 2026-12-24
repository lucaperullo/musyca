import Foundation

struct Suggestion: Identifiable {
  let track: Track
  let source: Video
  let fresh: Bool
  let votes: Int
  var why: String {
    if votes>1 { return "Matched \(votes) of your picks · \(source.title)" }
    return (fresh ? "New artist · " : "Similar to ") + source.title + " · " + source.artist
  }
  var id: String { track.id }
}

enum RadioMix {
  static func seeds(hearts: [Video], groups: [[Video]], focus: Video? = nil,
                    model: DiscoveryTaste = DiscoveryTaste()) -> [Video] {
    var pool = hearts + groups.flatMap { $0 }
    var seen = Set<String>()
    // Episodes are no music to start from.
    pool = pool.filter { $0.podcast != true && seen.insert($0.id).inserted && !model.dislikes.never($0) }
    let scored = pool.map { ($0, model.seedScore($0) + Double.random(in: 0...1)) }.sorted { $0.1 > $1.1 }
    var artists = Set<String>()
    var chosen = [Video]()
    func add(_ song: Video) {
      if chosen.count < 6 && artists.insert(normal(song.artist)).inserted { chosen.append(song) }
    }
    if let focus { add(focus) }
    if !hearts.isEmpty && !groups.isEmpty {
      let ids = Set(hearts.map(\.id))
      if let liked = scored.first(where: { ids.contains($0.0.id) }) { add(liked.0) }
      if let playlist = scored.first(where: { !ids.contains($0.0.id) }) { add(playlist.0) }
    }
    for pair in scored { add(pair.0) }
    return chosen
  }
  static func normal(_ s: String) -> String {
    String(
      s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).filter {
        $0.isLetter || $0.isNumber
      })
  }

  // Mix new connections into each request without losing the selected taste.
  static func continuation(_ anchors: [Video], from prior: [Suggestion], hidden: Set<String>,
                           used: Set<String>, model: DiscoveryTaste) -> [Video] {
    guard !prior.isEmpty else { return anchors }
    let links = prior.suffix(60).compactMap { pick -> Video? in
      guard !hidden.contains(pick.id), let video=pick.track.video, !used.contains(video.id),
            !model.dislikes.never(video) else {return nil}
      return video
    }
    let scored = links.map { ($0, model.seedScore($0) + Double.random(in: 0...0.6)) }
      .sorted { $0.1 > $1.1 }.map { $0.0 }
    var seen=Set<String>()
    let pool = Array(anchors.prefix(3)) + scored + Array(anchors.dropFirst(3))
    return Array(pool.filter { seen.insert(normal($0.artist)).inserted }.prefix(6))
  }

  static func rank(
    _ stations: [(Video, [Video])], known: [Track], hidden: Set<String>, wider: Bool,
    previous: Set<String>, focused: String? = nil, history: [Suggestion] = []
  ) -> [Suggestion] {
    func fingerprint(_ name: String, _ artist: String) -> String {
      normal(name) + "|" + normal(artist)
    }
    let model = DiscoveryTaste()
    let excluded = Set(known.map(\.id)).union(hidden).union(stations.map { "yt-"+$0.0.id }).union(history.map(\.id))
    var titles = Set(known.map { fingerprint($0.title, $0.artist) })
    for pick in history { titles.insert(fingerprint(pick.track.title,pick.track.artist)) }
    let recentArtists = Set(history.suffix(6).map { normal($0.track.artist) })
    let familiar = Set(known.map { normal($0.artist) })
    var groups = [String:[(Video,Video,Int)]]()
    for (seed, items) in stations {
      var stationIDs = Set<String>()
      for (rank,v) in items.enumerated() {
        let artist = normal(v.artist)
        let id = "yt-"+v.id
        guard stationIDs.insert(id).inserted, !artist.isEmpty, !v.title.isEmpty,
              (40..<1200).contains(v.seconds), !excluded.contains(id),
              !recentArtists.contains(artist), !titles.contains(fingerprint(v.title,v.artist)),
              !wider || !familiar.contains(artist), !model.dislikes.never(v) else { continue }
        groups[id,default:[]].append((v,seed,rank))
      }
    }
    var scored = [(Suggestion,Double)]()
    for (id,matches) in groups {
      var best: (Suggestion,Double)?
      for (v,seed,rank) in matches {
        let fresh = !familiar.contains(normal(v.artist))
        let pick = Suggestion(track:.online(v),source:seed,fresh:fresh,votes:matches.count)
        let value = model.utility(v,seed:seed,fresh:fresh,rank:rank,votes:matches.count)
          - (previous.contains(id) ? 1 : 0) + (seed.id == focused ? 1.45 : 0)
        if value > (best?.1 ?? -.infinity) { best=(pick,value) }
      }
      if let best { scored.append(best) }
    }
    var selected=[Suggestion](), artists=Set<String>(), sourceCount=[String:Int]()
    while !scored.isEmpty && selected.count<30 {
      let explore = selected.count % 3 == 2 && scored.contains { $0.0.fresh }
      func priority(_ pair: (Suggestion,Double)) -> Double {
        let pick=pair.0
        let saturation = Double(sourceCount[pick.source.id,default:0])*0.28
        return pair.1 - saturation - (explore && !pick.fresh ? 10 : 0)
      }
      guard let index=scored.indices.max(by: { priority(scored[$0])<priority(scored[$1]) }) else {break}
      let pick=scored.remove(at:index).0
      let artist=normal(pick.track.artist)
      guard !artists.contains(artist),titles.insert(fingerprint(pick.track.title,pick.track.artist)).inserted else {continue}
      artists.insert(artist)
      selected.append(pick)
      sourceCount[pick.source.id,default:0]+=1
      scored.removeAll { normal($0.0.track.artist)==artist }
    }
    return selected
  }

  /// Station songs by votes and taste, without the chosen and the hidden. Known ones are welcome.
  static func order(_ stations: [(Video, [Video])], chosen: [Track], hidden: Set<String>, model: DiscoveryTaste) -> [Track] {
    var found: [String: (video: Video, seed: Video, rank: Int, votes: Int)] = [:]
    for (seed, items) in stations {
      var seen = Set<String>()
      for (rank, video) in items.enumerated() where seen.insert(video.id).inserted {
        if let entry = found[video.id] {
          found[video.id] = (entry.video, entry.seed, min(entry.rank, rank), entry.votes + 1)
        } else {
          found[video.id] = (video, seed, rank, 1)
        }
      }
    }
    var ids = Set(chosen.map(\.id)).union(hidden)
    var titles = Set(chosen.map { normal($0.title) + "|" + normal($0.artist) })
    var scored: [(video: Video, value: Double)] = []
    for entry in found.values where (40...1200).contains(entry.video.seconds) && !entry.video.title.isEmpty
      && !model.dislikes.never(entry.video) {
      let value = model.utility(entry.video, seed: entry.seed, fresh: false, rank: entry.rank, votes: entry.votes)
      scored.append((entry.video, value))
    }
    scored.sort { $0.value != $1.value ? $0.value > $1.value : $0.video.id < $1.video.id }
    var songs: [Track] = []
    for item in scored {
      let song = Track.online(item.video)
      if ids.insert(song.id).inserted && titles.insert(normal(song.title) + "|" + normal(song.artist)).inserted {
        songs.append(song)
      }
    }
    return songs
  }

  /// An order that stays the same through one day.
  static func shuffled(_ id: String, _ day: String) -> UInt64 {
    (id + day).utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
  }

  static func stations(_ seeds: [Video]) async -> [(Video, [Video])] {
    await withTaskGroup(of: (Int, [Video]).self) { group in
      for (index, seed) in seeds.enumerated() {
        group.addTask { (index, (try? await Catalog.neighbours(of: seed)) ?? []) }
      }
      var results = [(Int, [Video])]()
      for await row in group where !row.1.isEmpty { results.append(row) }
      return results.sorted { $0.0 < $1.0 }.map { (seeds[$0.0], $0.1) }
    }
  }
}
