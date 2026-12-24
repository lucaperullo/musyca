import Foundation

// A small online logistic model. Anonymous household favourites seed the
// candidate pool. Only this device's own interactions train its preferences.
struct DiscoveryTaste {
  private struct State: Codable {
    var weights: [String:Double] = [:]
    var recent: [String] = []
    var seeds: [String] = []
    var context: [String:[String]] = [:]
  }
  private let defaults: UserDefaults
  private static let key = "music.discovery.v1"
  private var state: State
  let dislikes: Dislikes
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    dislikes = .load(defaults)
    state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self,from:$0) } ?? State()
  }
  private func store() {
    if let data = try? JSONEncoder().encode(state) { defaults.set(data,forKey: Self.key) }
  }
  static func reset() { UserDefaults.standard.removeObject(forKey: key) }
  private func features(_ song: Video, _ source: Video, _ fresh: Bool) -> [String] {
    ["artist:"+RadioMix.normal(song.artist),"seed:"+source.id,
     "source:"+RadioMix.normal(source.artist),fresh ? "new" : "familiar"]
  }
  private func prediction(_ fields: [String]) -> Double {
    let z = fields.reduce(0.0) { $0 + (state.weights[$1] ?? 0) }
    return 1/(1+exp(-z))
  }
  enum Signal { case like, more, skip, hide, finish }
  static func learn(_ song: Track, _ signal: Signal) {
    var model = DiscoveryTaste()
    model.update(song,signal)
  }
  mutating func update(_ song: Track, _ signal: Signal) {
    // Episodes teach nothing about music.
    guard !song.episode else { return }
    let context = state.context[song.id]
    guard context != nil || signal == .like || signal == .more || signal == .hide else { return }
    let fields = context ?? ["artist:"+RadioMix.normal(song.artist)]
    let positive = signal == .like || signal == .more || signal == .finish
    let strength: Double
    switch signal {
    case .more,.hide: strength=1.0
    case .like: strength=0.82
    case .skip: strength=0.39
    case .finish: strength=0.34
    }
    let delta = ((positive ? 1.0 : 0.0)-prediction(fields))*strength
    state.weights = state.weights.mapValues { $0 * 0.991 }.filter { abs($0.value) > 0.015 }
    for (index,field) in fields.enumerated() {
      let rate = [0.8,0.64,0.44,0.18][index]
      let next = (state.weights[field] ?? 0) + delta*rate
      state.weights[field] = max(-2.2,min(2.2,next))
    }
    store()
  }
  func seedScore(_ song: Video) -> Double {
    let artist = RadioMix.normal(song.artist)
    let affinity = (state.weights["artist:"+artist] ?? 0)+(state.weights["source:"+artist] ?? 0)
    return 0.45*affinity + (state.weights["seed:"+song.id] ?? 0) - (state.seeds.contains(song.id) ? 1.1 : 0)
  }
  func utility(_ song: Video, seed: Video, fresh: Bool, rank: Int, votes: Int) -> Double {
    let p = prediction(features(song,seed,fresh))
    let fatigue = state.recent.contains("yt-"+song.id) ? 1.6 : 0
    return 2.2*p + 1.3/(1+0.12*Double(rank)) + log(Double(votes))*0.54 + (fresh ? 0.15 : 0) - fatigue
      - 1.3 * min(3, dislikes.weight(song))
  }
  mutating func presented(_ picks: [Suggestion], sources: [Video]) {
    for pick in picks.prefix(15) {
      guard let song=pick.track.video else { continue }
      state.context[pick.id]=features(song,pick.source,pick.fresh)
    }
    let ids = picks.prefix(15).map(\.id)
    let seedIDs = sources.map(\.id)
    state.recent = Array((ids + state.recent.filter { !ids.contains($0) }).prefix(120))
    state.seeds = Array((seedIDs + state.seeds.filter { !seedIDs.contains($0) }).prefix(18))
    let keep = Set(state.recent)
    state.context = state.context.filter { keep.contains($0.key) }
    store()
  }
}
