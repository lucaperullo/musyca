import SwiftUI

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
    pool = pool.filter { seen.insert($0.id).inserted }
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
      guard !hidden.contains(pick.id), let video=pick.track.video, !used.contains(video.id) else {return nil}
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
              !wider || !familiar.contains(artist) else { continue }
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

struct DiscoverPage: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @ObservedObject var store: PlaylistStore
  @ObservedObject var favourites: Favourites
  @Binding var expanded: Bool
  @Binding var tab: Int
  @State private var focusTrack: Video?
  @AppStorage("continuousDiscovery") private var continuous = true
  @State private var page = 0
  @State private var finishedPage = -1
  @State private var usedSeeds = Set<String>()
  @State private var reserve: [Suggestion] = []
  @State private var nearEnd = false
  @State private var choice = "all"
  @State private var wider = false
  @State private var picks: [Suggestion] = []
  @State private var loading = false
  @State private var problem: String?
  @State private var generation = 0
  @State private var loaded = ""
  @AppStorage("hiddenDiscoveries") private var exclusions = ""
  private var hidden: Set<String> { Set(exclusions.split(separator: ",").map(String.init)) }
  private var playlists: [Playlist] { store.lists.filter { $0.seeds.contains { $0.video != nil } } }
  private var hearts: [Video] { favourites.songs.compactMap(\.video) }
  private var options: [(String, String)] {
    var items = [("all", "For You")]
    if !hearts.isEmpty { items.append(("hearts", "Favourites")) }
    return items + playlists.map { ($0.id.uuidString, $0.name) }
  }
  private var active: String { options.contains { $0.0 == choice } ? choice : "all" }
  private var request: String { "\(active)/\(wider)/\(generation)/\(options.count>1)" }
  private var fetchID: String { request + "/" + String(page) }
  private var displayed: [Suggestion] {
    let ids = hidden
    return picks.filter { !ids.contains($0.id) }
  }
  private func loadMore(manual: Bool = false) {
    guard (manual || (continuous && nearEnd && problem == nil)), !expanded,
          tab == 3, !loading, loaded == request, finishedPage == page, !picks.isEmpty else { return }
    page += 1
  }

  private func fetch() async {
    let key = request, ticket = fetchID
    let appending = loaded == key && !picks.isEmpty
    let prior = appending ? picks : []
    let previous = Set(displayed.suffix(30).map(\.id))
    if !appending {
      reserve.removeAll()
      usedSeeds.removeAll()
      nearEnd = false
    }
    loading = true
    problem = nil
    let selected = active
    let groups = playlists.filter { selected == "all" || selected == $0.id.uuidString }.map {
      $0.seeds.compactMap(\.video)
    }
    let focus = focusTrack
    let anchors = RadioMix.seeds(
      hearts: selected == "hearts" || selected == "all" ? hearts : [], groups: groups, focus: focus)
    let known = favourites.songs + library.recent + library.tracks + store.lists.flatMap(\.tracks)
    let muted = hidden, onlyNew = wider
    let invalid = muted.union(known.map(\.id))
    var batch = reserve.filter { !invalid.contains($0.id) }
    var sources: [Video] = []
    if batch.isEmpty && !anchors.isEmpty {
      var used = usedSeeds
      // At most one extra expansion if the first set of stations overlaps the feed.
      for _ in 0..<2 {
        let bases = RadioMix.continuation(anchors,from:prior,hidden:muted,used:used,model:DiscoveryTaste())
        let stations = await RadioMix.stations(bases)
        guard !Task.isCancelled, ticket == fetchID else {return}
        if stations.isEmpty {
          problem = "Can’t reach the music catalogue. Your mix is still here."
          break
        }
        let currentSources = stations.map { $0.0 }
        sources += currentSources
        used.formUnion(currentSources.map(\.id))
        batch = await Task.detached(priority: .userInitiated) {
          RadioMix.rank(stations,known:known,hidden:muted,wider:onlyNew,previous:previous,
                        focused:focus?.id,history:prior)
        }.value
        guard !Task.isCancelled, ticket == fetchID else { return }
        if !batch.isEmpty || prior.isEmpty || bases.allSatisfy({ anchors.contains($0) }) {break}
      }
    }
    guard !Task.isCancelled, ticket == fetchID else {return}
    let blocked = hidden.union(favourites.songs.map(\.id))
    batch.removeAll { blocked.contains($0.id) }
    let next = Array(batch.prefix(15))
    reserve = Array(batch.dropFirst(next.count))
    usedSeeds.formUnion(sources.map(\.id))
    picks = prior + next
    if next.isEmpty && problem == nil {
      problem = "No fresh matches right now. Try a different mix or refresh."
    }
    if !next.isEmpty {
      var model=DiscoveryTaste()
      model.presented(next,sources:sources)
    }
    loaded = key
    finishedPage = page
    loading = false
  }

  private func play(_ first: Track, _ items: [Track]) {
    Task {
      await library.playFavourite(first, queue: items)
      guard library.current?.id == first.id else { return }
      expanded = true
      let start = library.elapsed
      try? await Task.sleep(for:.seconds(35))
      if !Task.isCancelled, library.current?.id == first.id, library.playing,
         !library.buffering, (25...45).contains(library.elapsed-start) {
        DiscoveryTaste.learn(first,.finish)
      }
    }
  }
  private func row(_ pick: Suggestion, _ items: [Track]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      MusicRow(
        song: pick.track, current: library.current?.id == pick.id, playing: library.playing,
        action: {
          guard let offset=items.firstIndex(where: { $0.id == pick.id }) else {return}
          play(pick.track, Array(items.dropFirst(offset).prefix(15)))
        }
      ) {
        FavouriteButton(pick.track, library: library)
        Menu {
          QueueActions(track: pick.track, library: library)
          Button("More like this", systemImage: "waveform") {
            DiscoveryTaste.learn(pick.track,.more)
            focusTrack = pick.track.video
            generation += 1
          }
          Button("Not for me", systemImage: "hand.thumbsdown") {
            DiscoveryTaste.learn(pick.track,.hide)
            exclusions = hidden.union([pick.id]).joined(separator: ",")
          }
        } label: {
          Image(systemName: "ellipsis").frame(width: 36, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Song options")
      }
      Label(pick.why, systemImage: "sparkles")
        .font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 68).padding(
          .bottom, 10)
      Divider().padding(.leading, 68)
    }
  }
  private var filters: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(options, id: \.0) { item in
          Button {
            focusTrack = nil
            choice = item.0
            generation += 1
          } label: {
            Text(item.1).font(.subheadline.weight(.semibold))
              .padding(.horizontal, 16).frame(height: 38)
              .foregroundStyle(active == item.0 ? Color.white : Color.primary)
              .background(active == item.0 ? Color.pink : Color.primary.opacity(0.08), in: .capsule)
          }.buttonStyle(TouchFeedback()).accessibilityAddTraits(active == item.0 ? .isSelected : [])
        }
      }
    }.scrollIndicators(.hidden).contentMargins(.horizontal, 20, for: .scrollContent).padding(
      .horizontal, -20)
  }
  var body: some View {
    let mix = displayed
    let items = mix.map(\.track)
    let startingMix = Array(items.prefix(15))
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        TitleRow(title: "Discover") {
          if options.count > 1 {
            Button {
              generation += 1
            } label: {
              GlassIcon(icon: "arrow.clockwise")
            }.accessibilityLabel("Refresh mix").disabled(loading)
            Menu {
              Toggle("Continuous feed", isOn: $continuous)
              Toggle("New artists only", isOn: $wider)
              Button("Reset discovery learning",systemImage:"arrow.counterclockwise") {
                DiscoveryTaste.reset()
                focusTrack=nil
                generation += 1
              }
              if !hidden.isEmpty {
                Button("Restore hidden songs") {
                  exclusions = ""
                  generation += 1
                }
              }
            } label: {
              GlassIcon(icon: "slider.horizontal.3", selected: wider)
            }.accessibilityLabel("Tune mix")
          }
        }
        if options.count == 1 {
          ContentUnavailableView {
            Label("What do you love?", systemImage: "heart.circle")
          } description: {
            Text(
              "Heart a song in Search or add it to a playlist. Discover uses those songs to find music for you."
            )
          } actions: {
            Button("Find music") { tab = 1 }.buttonStyle(.borderedProminent)
          }.frame(maxWidth: .infinity)
          .padding(.top, 65)
        } else {
          filters.padding(.vertical, 14)
          if let focusTrack {
            Button {
              self.focusTrack = nil
              generation += 1
            } label: {
              Label("More like " + focusTrack.title, systemImage:"xmark.circle.fill")
                .lineLimit(1).font(.subheadline.weight(.semibold))
            }.padding(.bottom,10)
          }
          HStack {
            Text(wider ? "New artists" : "Your discovery mix").font(.title2.bold())
            Spacer()
            if !items.isEmpty && !loading {
              Button {
                store.sheet = .new(startingMix)
              } label: {
                Label("Save mix", systemImage: "plus.circle.fill").font(
                  .subheadline.weight(.semibold)
                ).frame(minHeight: 44)
              }
            }
          }
          if loaded != request || (loading && picks.isEmpty) {
            ProgressView("Finding songs…").frame(maxWidth: .infinity).padding(.top, 55)
          } else if items.isEmpty {
            ContentUnavailableView {
              Label("Try another mix", systemImage: "music.note")
            } description: {
              Text(problem ?? "Try another playlist or heart more songs to widen your mix.")
            } actions: {
              Button("Refresh") { generation += 1 }
            }.frame(maxWidth: .infinity)
          } else {
            Text(continuous ? "Keep scrolling for more matches. Play or save the first 15 as a mix." : "Choose More like this in ••• to tune your next picks.").font(.subheadline)
              .foregroundStyle(.secondary).padding(.bottom, 16)
            PlayActions(songs: startingMix, start: play).padding(.bottom, 10)
            ForEach(mix) { pick in row(pick, items) }
            VStack(spacing: 10) {
              if let problem {
                Text(problem).foregroundStyle(.secondary).font(.subheadline)
              }
              if loading {
                ProgressView("Finding more matches…")
              } else if !continuous || problem != nil || nearEnd {
                Button { loadMore(manual:true) } label: {
                  Label(problem == nil ? "Load more" : "Try again",systemImage:"arrow.clockwise")
                    .font(.headline).frame(maxWidth:.infinity,minHeight:48)
                    .glassEffect(.regular.interactive(),in:.capsule)
                }.buttonStyle(TouchFeedback())
              }
            }.frame(maxWidth:.infinity).padding(.top,16)
          }
        }
      }.padding(.horizontal, 20).padding(.bottom, 32)
    }.responsiveScroll().pageWash(items.first)
      .onScrollGeometryChange(for: Bool.self) { g in
        g.contentSize.height > 0 && g.contentSize.height - g.visibleRect.maxY < 550
      } action: { _, close in
        nearEnd = close
        if close { loadMore() }
      }
      .onChange(of: continuous) { _, enabled in if enabled { loadMore() } }
      .onChange(of: expanded) { _, open in if !open { loadMore() } }
      .onChange(of: tab) { _, value in if value == 3 { loadMore() } }
      .id(request)
      .task(id: fetchID) {
        if loaded != request || finishedPage != page { await fetch() }
      }
  }
}
