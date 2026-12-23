import SwiftUI

struct HeartState: Decodable {
  let heartVersion: Int64
  let hearts: [Track]
  var heartAliases: [String:String]? = nil
}
struct HeartEdit: Codable {
  let id: UUID
  let song: Track
  let liked: Bool
}
struct HeartUpdate: Encodable {
  let imports: [Track]
  let changes: [HeartEdit]
}

// Keep the optimistic state and its unsent edits in the same atomic file.
private struct SavedHearts: Codable {
  var songs: [Track] = []
  var version: Int64 = -1
  var aliases: [String:String]?
  var pending: [HeartEdit] = []
}

@MainActor
final class Favourites: ObservableObject {
  @Published private var state = SavedHearts()
  private var ids = Set<String>()
  private let file: URL
  private var loadError: Error?
  private var sending = false
  var songs: [Track] { state.songs }
  var revision: Int64 { state.version }
  var watchRevision: Int64 { state.aliases == nil ? -1 : state.version }
  private func identity(_ song: Track) -> String { state.aliases?[song.id] ?? song.id }

  init(directory: URL = Track.directory) {
    file = directory.appendingPathComponent("favourites.json")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: file.path) {
        let data = try Data(contentsOf: file)
        if let saved = try? JSONDecoder().decode(SavedHearts.self, from: data) {
          state = saved
        } else {
          let previous = try JSONDecoder().decode([Track].self, from: data)
          var unique = Set<String>()
          state.songs = previous.filter { unique.insert($0.id).inserted }
        }
      }
      ids = Set(state.songs.map(identity))
    } catch { loadError = error }
  }
  func contains(_ song: Track) -> Bool { ids.contains(identity(song)) }

  private func store(_ next: SavedHearts) throws {
    if let loadError { throw loadError }
    try JSONEncoder().encode(next).write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    ids = Set(next.songs.map { next.aliases?[$0.id] ?? $0.id })
    state = next
  }

  @discardableResult
  func toggle(_ song: Track) throws -> Bool {
    var next = state
    let adding = !contains(song)
    if adding { next.songs.insert(song, at: 0) } else { next.songs.removeAll { identity($0) == identity(song) } }
    next.pending.removeAll { identity($0.song) == identity(song) }
    next.pending.append(HeartEdit(id: UUID(), song: song, liked: adding))
    try store(next)
    return adding
  }

  private func accept(_ response: HeartState, ack: Set<UUID>) throws {
    var next = state
    next.pending.removeAll { ack.contains($0.id) }
    if response.heartVersion >= state.version {
      next.aliases = response.heartAliases ?? next.aliases ?? [:]
      next.songs = response.hearts
      next.version = response.heartVersion
    }
    let names = next.aliases ?? [:]
    for change in next.pending {
      let key = names[change.song.id] ?? change.song.id
      next.songs.removeAll { (names[$0.id] ?? $0.id) == key }
      if change.liked { next.songs.insert(change.song, at: 0) }
    }
    try store(next)
  }

  func receive(_ value: Status) throws {
    guard revision >= 0, let version = value.heartVersion, version > watchRevision,
      let songs = value.hearts
    else { return }
    try accept(HeartState(heartVersion: version, hearts: songs, heartAliases: value.heartAliases), ack: [])
  }

  func flush(_ library: Library) async {
    guard !sending, loadError == nil, library.online else { return }
    sending = true
    defer { sending = false }
    do {
      while state.version < 0 || !state.pending.isEmpty {
        let changes = state.pending
        let request = HeartUpdate(imports: state.version < 0 ? state.songs : [], changes: changes)
        let result = try await library.api.hearts(request)
        try accept(result, ack: Set(changes.map(\.id)))
      }
    } catch { if !Task.isCancelled { library.notice = "Favourites waiting to sync." } }
  }
}

struct FavouriteButton: View {
  @ObservedObject var library: Library
  @ObservedObject var favourites: Favourites
  let song: Track
  var compact: Bool
  @State private var failure: String?

  init(_ song: Track, library: Library, compact: Bool = false) {
    self.song = song
    self.library = library
    favourites = library.favourites
    self.compact = compact
  }

  var body: some View {
    let liked = favourites.contains(song)
    Button {
      do {
        let added = try favourites.toggle(song)
        if added { DiscoveryTaste.learn(song,.like) }
        Task { await favourites.flush(library) }
        let title = added ? "Added to Favourites" : "Removed from Favourites"
        let target = song
        library.player.show(
          MusicNotice(
            title: title, detail: song.title, icon: "heart.fill", cover: song, action: "Undo",
            run: { [weak owner = library] in
              guard let library = owner, library.favourites.contains(target) == added else {
                return
              }
              do {
                let restored = try library.favourites.toggle(target)
                Task {
                  await library.favourites.flush(library)
                  if restored { await library.prepareFavourite(target) }
                }
              } catch { library.problem = error.localizedDescription }
            }))
        if added {
          Task { await library.prepareFavourite(song) }
        } else if song.video != nil && FileManager.default.fileExists(atPath: song.artworkFile.path)
        {
          try? FileManager.default.removeItem(at: song.artworkFile)
        }
      } catch { failure = error.localizedDescription }
    } label: {
      Image(systemName: liked ? "heart.fill" : "heart")
        .font(compact ? .body.weight(.medium) : .title3.weight(.medium))
        .foregroundStyle(liked ? Color.pink : .primary)
        .symbolEffect(.bounce, value: liked)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }
    .buttonStyle(TouchFeedback(scale: 0.92))
    .accessibilityLabel(liked ? "Remove from Favourites" : "Add to Favourites")
    .accessibilityHint(song.title)
    .sensoryFeedback(.selection, trigger: liked)
    .alert(
      "Couldn’t update Favourites",
      isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
    ) {
      Button("OK") {}
    } message: {
      Text(failure ?? "")
    }
  }
}

struct FavouriteSongs: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @ObservedObject var favourites: Favourites
  @Binding var expanded: Bool
  @Binding var tab: Int
  @State private var query = ""
  @State private var offlineOnly = false
  @State private var sortByTitle = false

  private var songs: [Track] {
    let current = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var results = favourites.songs.map { current[$0.id] ?? $0 }.filter {
      (!offlineOnly || $0.saved)
        && (query.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(query))
    }
    if sortByTitle {
      results.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    return results
  }

  private func start(_ item: Track, queue: [Track]) {
    Task {
      await library.playFavourite(item, queue: queue)
      if library.current?.id == item.id { expanded = true }
    }
  }

  @State private var showSearch = false

  private var highlight: some View {
    ZStack {
      let covers = Array(favourites.songs.prefix(3))
      ForEach(Array(covers.enumerated().reversed()), id: \.element.id) { index, item in
        let angle = index == 0 ? 0.0 : (index == 1 ? -13.0 : 13.0)
        Cover(track: item, radius: 14)
          .frame(width: 124, height: 124)
          .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
          .rotationEffect(.degrees(angle))
          .offset(x: angle * 4.2, y: index == 0 ? 0 : 7)
      }
      if covers.isEmpty {
        RoundedRectangle(cornerRadius: 20).fill(
          .linearGradient(
            colors: [.pink, .red, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .frame(width: 134, height: 134)
        .overlay { Image(systemName: "heart.fill").font(.system(size: 56)).foregroundStyle(.white) }
        .shadow(color: .pink.opacity(0.3), radius: 20, y: 14)
        .rotationEffect(.degrees(-8))
      }
    }.frame(maxWidth: .infinity, minHeight: 172).accessibilityHidden(true)
  }

  private func item(_ track: Track, queue: [Track]) -> some View {
    MusicRow(
      song: track, current: library.current?.id == track.id, playing: library.playing,
      action: {
        if library.current?.id == track.id { expanded = true } else { start(track, queue: queue) }
      }
    ) {
      if !track.saved && track.video == nil && library.online {
        Button("Save on \(Output.phone.rawValue)", systemImage: "icloud.and.arrow.down") {
          Task { await library.save(track) }
        }.buttonStyle(TouchFeedback()).labelStyle(.iconOnly)
      }
      FavouriteButton(track, library: library)
    }.contextMenu {
      QueueActions(track: track, library: library)
      if let video = track.video {
        ShareLink(item: video.musicURL) { Label("Share Song", systemImage: "square.and.arrow.up") }
      } else if track.saved {
        ShareLink(item: track.url) { Label("Share Audio", systemImage: "square.and.arrow.up") }
      }
    }
  }

  var body: some View {
    let filtered = songs
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        TitleRow(title: "Favourites") {
          if !favourites.songs.isEmpty {
            Button {
              withAnimation(.easeOut(duration: 0.17)) {
                showSearch.toggle()
                query = ""
              }
            } label: {
              GlassIcon(icon: showSearch ? "xmark" : "magnifyingglass")
            }.accessibilityLabel(showSearch ? "Close search" : "Search favourites")
            Menu {
              Picker("Sort", selection: $sortByTitle) {
                Text("Recently added").tag(false)
                Text("Song title").tag(true)
              }
            } label: {
              GlassIcon(icon: "arrow.up.arrow.down")
            }.accessibilityLabel("Sort")
          }
        }.buttonStyle(TouchFeedback())
        if favourites.songs.isEmpty {
          VStack(spacing: 16) {
            highlight
            Text("Save the songs you love").font(.title2.bold())
            Text("Tap the heart on a song to find it here.").foregroundStyle(.secondary)
            Button {
              tab = 1
            } label: {
              Label("Search YouTube Music", systemImage: "magnifyingglass").font(.headline)
                .padding(.horizontal, 22).frame(minHeight: 49).foregroundStyle(.white).background(
                  .pink.gradient, in: .capsule)
            }.buttonStyle(TouchFeedback()).padding(.top, 5)
          }.multilineTextAlignment(.center).padding(.top, 58).frame(maxWidth: .infinity)
        } else {
          if showSearch {
            SearchBox(query: $query, hint: "Find a favourite").padding(.vertical, 13)
          } else {
            highlight
            if !filtered.isEmpty {
              PlayActions(songs: filtered, start: start).padding(.top, 9).padding(.bottom, 19)
            }
          }
          HStack {
            Text(filtered.count == 1 ? "1 song" : "\(filtered.count) songs").font(.headline)
            Spacer()
            Button {
              withAnimation(.easeOut(duration: 0.18)) { offlineOnly.toggle() }
            } label: {
              Label(
                "On \(Output.phone.rawValue)",
                systemImage: offlineOnly ? "checkmark.circle.fill" : "arrow.down.circle"
              )
              .font(.subheadline.weight(.medium)).foregroundStyle(
                offlineOnly ? Color.pink : Color.secondary
              )
              .frame(minHeight: 44)
            }.buttonStyle(TouchFeedback()).accessibilityValue(offlineOnly ? "Enabled" : "Disabled")
          }
          if filtered.isEmpty {
            if !query.isEmpty {
              ContentUnavailableView.search(text: query)
            } else {
              ContentUnavailableView(
                "No saved audio", systemImage: "arrow.down.circle",
                description: Text("This filter shows songs you can play offline."))
            }
          } else {
            ForEach(filtered) { track in item(track, queue: filtered) }
          }
        }
      }.padding(.horizontal, 20).padding(.bottom, 26)
    }.responsiveScroll().scrollDismissesKeyboard(.immediately)
      .pageWash(favourites.songs.first)
      .onChange(of: favourites.songs.isEmpty) { _, empty in
        if empty {
          showSearch = false
          query = ""
          offlineOnly = false
        }
      }
  }
}

extension Library {
  func prepareFavourite(_ song: Track) async {
    if song.video != nil {
      await syncHeartDownloads()
      if let cover = await song.image(), favourites.contains(song) {
        try? cover.jpegData(compressionQuality: 0.87)?.write(to: song.artworkFile, options: .atomic)
      }
    } else if online && !song.saved && song.remote != nil {
      await save(song)
    }
  }

  func playFavourite(_ item: Track, queue: [Track]) async {
    if player.television != nil { return player.play(item, in: queue) }
    guard !commandBusy else { return }
    if useHome && !localHostOnly && queue.contains(where: { $0.video != nil }) {
      let i = queue.firstIndex(of: item) ?? 0
      await playHosted(item, group: Array(queue.dropFirst(i).prefix(100)))
      return
    }
    if !queue.contains(where: { $0.video != nil }) {
      await play(item, list: queue)
      return
    }
    if remoteTrack != nil {
      remoteTrack = nil
      status = nil
    }
    commandBusy = true
    defer { commandBusy = false }
    if item.video == nil && !item.saved {
      guard online, let live = tracks.first(where: { $0.id == item.id }), live.remote != nil else {
        problem = "Connect to your home server to save this song."
        return
      }
      await save(live)
      guard item.saved else { return }
    }
    player.play(item, in: queue.filter { $0.video != nil || $0.saved })
  }
}
