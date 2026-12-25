import SwiftUI

/// Discover's feed. It belongs to the app, not to the page: it goes on loading with the page away, the
/// player open or the app in the background, and hands what it finds to the queue that plays it.
@MainActor
final class DiscoveryFeed: ObservableObject {
  private unowned let library: Library
  @Published var choice = "all"
  @Published var wider = false
  @Published var focus: Video?
  @Published private var generation = 0
  @Published private(set) var picks: [Suggestion] = []
  @Published private(set) var loading = false
  @Published private(set) var problem: String?
  /// The request `picks` answers
  @Published private(set) var loaded = ""
  private var requested = ""
  private var reserve: [Suggestion] = []
  private var usedSeeds = Set<String>()
  private var ticket = 0
  private var task: Task<Void, Never>?
  /// The queue came from here
  private(set) var following = false
  /// Songs already given to the queue or passed over when it started
  private var seen = Set<String>()
  private var sent = Set<String>()
  private var adding = false
  /// The song and queue length a load or an add was last tried at, so that nothing is asked for over
  /// and over while the home keeps reporting the same.
  private var looked = ""
  private var failed = ""

  init(_ library: Library) { self.library = library }

  private var continuous: Bool { UserDefaults.standard.object(forKey: "continuousDiscovery") as? Bool ?? true }
  var hidden: Set<String> {
    Set((UserDefaults.standard.string(forKey: "hiddenDiscoveries") ?? "").split(separator: ",").map(String.init))
      .union(library.dislikes.songs.map(\.id))
  }
  private var playlists: [Playlist] {
    library.playlists.lists.filter { $0.seeds.contains { $0.video != nil && !$0.episode } }
  }
  private var hearts: [Video] { library.favourites.songs.filter { !$0.episode }.compactMap(\.video) }
  var options: [(String, String)] {
    var items = [("all", "For You")]
    if !hearts.isEmpty { items.append(("hearts", "Favourites")) }
    return items + playlists.map { ($0.id.uuidString, $0.name) }
  }
  var active: String { options.contains { $0.0 == choice } ? choice : "all" }
  var request: String { "\(active)/\(wider)/\(generation)/\(options.count > 1)" }
  var displayed: [Suggestion] {
    let ids = hidden
    return picks.filter { !ids.contains($0.id) && !library.neverSuggested($0.track) }
  }

  func start() {
    guard loaded != request, requested != request || !loading else { return }
    load()
  }
  func refresh() {
    generation += 1
    start()
  }
  func more() {
    guard loaded == request, !loading, !picks.isEmpty else { return }
    load()
  }

  private func load() {
    ticket += 1
    requested = request
    loading = true
    problem = nil
    task?.cancel()
    task = Task { [ticket] in await fetch(ticket) }
  }

  private func fetch(_ turn: Int) async {
    library.weighDislikes()
    let key = requested
    let appending = loaded == key && !picks.isEmpty
    let prior = appending ? picks : []
    let previous = Set(displayed.suffix(30).map(\.id))
    if !appending {
      reserve.removeAll()
      usedSeeds.removeAll()
    }
    let selected = active
    let groups = playlists.filter { selected == "all" || selected == $0.id.uuidString }.map {
      $0.seeds.filter { !$0.episode }.compactMap(\.video)
    }
    let focus = focus
    let anchors = RadioMix.seeds(
      hearts: selected == "hearts" || selected == "all" ? hearts : [], groups: groups, focus: focus)
    let known = library.favourites.songs + library.recent + library.tracks + library.playlists.lists.flatMap(\.tracks)
    let muted = hidden, onlyNew = wider
    let invalid = muted.union(known.map(\.id))
    var batch = reserve.filter { !invalid.contains($0.id) }
    var sources: [Video] = []
    if batch.isEmpty && !anchors.isEmpty {
      var used = usedSeeds
      // At most one extra expansion if the first set of stations overlaps the feed.
      for _ in 0..<2 {
        let bases = RadioMix.continuation(anchors, from: prior, hidden: muted, used: used, model: DiscoveryTaste())
        let stations = await RadioMix.stations(bases)
        guard turn == ticket else { return }
        if stations.isEmpty {
          problem = "Can’t reach the music catalogue. Your mix is still here."
          break
        }
        let currentSources = stations.map { $0.0 }
        sources += currentSources
        used.formUnion(currentSources.map(\.id))
        batch = await Task.detached(priority: .userInitiated) {
          RadioMix.rank(stations, known: known, hidden: muted, wider: onlyNew, previous: previous,
                        focused: focus?.id, history: prior)
        }.value
        guard turn == ticket else { return }
        if !batch.isEmpty || prior.isEmpty || bases.allSatisfy({ anchors.contains($0) }) { break }
      }
    }
    let blocked = hidden.union(library.favourites.songs.map(\.id))
    batch.removeAll { blocked.contains($0.id) }
    let next = Array(batch.prefix(15))
    reserve = Array(batch.dropFirst(next.count))
    usedSeeds.formUnion(sources.map(\.id))
    picks = prior + next
    if next.isEmpty && problem == nil {
      problem = "No fresh matches right now. Try a different mix or refresh."
    }
    if !next.isEmpty {
      var model = DiscoveryTaste()
      model.presented(next, sources: sources)
    }
    loaded = key
    loading = false
    // Only with something new, or an empty answer would be asked for again at once.
    if !next.isEmpty { top() }
  }

  // MARK: The music goes on

  /// The feed's songs went to the queue.
  func followed(_ songs: [Track]) {
    following = true
    // The home took the first 100; the rest of the feed goes there later.
    let taken = library.remoteTrack == nil ? songs : Array(songs.prefix(100))
    seen = Set(picks.map(\.id)).subtracting(songs.map(\.id)).union(taken.map(\.id))
    sent = Set(taken.map(\.id))
    looked = ""
    failed = ""
    top()
  }
  /// The feed's queue changed between this device and the home. What didn't go along can come later.
  func carried(_ songs: [Track], of all: [Track]) {
    following = true
    let ids = Set(songs.map(\.id))
    seen.subtract(Set(all.map(\.id)).subtracting(ids))
    sent = ids
    looked = ""
    failed = ""
    top()
  }
  /// Something else took the queue.
  func replaced() { following = false }

  /// Three songs or fewer to go: the next ones go to the end of the queue.
  func top() {
    guard following, continuous else { return }
    let queue = library.playbackQueue
    guard !queue.isEmpty else { return }
    let index = min(max(0, library.currentIndex), queue.count - 1)
    // Someone at home may have put other music on.
    if library.remoteTrack != nil && !queue[index...].contains(where: { sent.contains($0.id) }) {
      following = false
      return
    }
    guard queue.count - index - 1 <= 3 else { return }
    let queued = Set(queue.map(\.id))
    let fresh = displayed.map(\.track).filter { !seen.contains($0.id) && !queued.contains($0.id) }
    let place = "\(queue[index].id)/\(queue.count)"
    if !fresh.isEmpty {
      if place != failed { append(fresh, at: place) }
    } else if place != looked {
      looked = place
      if loaded != request { start() } else { more() }
    }
  }

  private func append(_ songs: [Track], at place: String) {
    if library.remoteTrack == nil {
      seen.formUnion(songs.map(\.id))
      sent.formUnion(songs.map(\.id))
      library.player.append(songs)
      return
    }
    guard !adding else { return }
    adding = true
    // The home takes at most 100 at a time.
    let some = Array(songs.prefix(100))
    Task {
      defer { adding = false }
      do {
        let items = try library.serverItems(some)
        seen.formUnion(some.map(\.id))
        sent.formUnion(some.map(\.id))
        library.sent.formUnion(some.map(\.id))
        library.follow(try await library.api.control("add", ["tracks": items]))
      } catch {
        seen.subtract(some.map(\.id))
        failed = place
        problem = error.localizedDescription
      }
    }
  }
}
