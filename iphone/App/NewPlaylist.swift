import SwiftUI

/// Stations asked for while playlists are made, each song once.
actor StationCache {
  static let shared = StationCache()
  private var kept: [String: [Video]] = [:]

  /// The stations of these songs. A file is known by its first search result.
  func of(_ songs: [Track]) async -> [(Video, [Video])] {
    var seeds: [Video] = []
    for song in songs {
      if let video = song.video {
        seeds.append(video)
      } else if let found = try? await Catalog.find(song.title + " " + song.artist).first {
        seeds.append(found)
      }
    }
    for (seed, items) in await RadioMix.stations(seeds.filter { kept[$0.id] == nil }) { kept[seed.id] = items }
    return seeds.compactMap { seed in kept[seed.id].map { (seed, $0) } }
  }
}

@MainActor
final class Ideas: ObservableObject {
  @Published private(set) var pool: [Track] = []
  @Published private(set) var busy = false
  @Published private(set) var problem: String?

  func load(_ source: PlaylistIdeas.Source, _ library: Library) async {
    problem = nil
    busy = false
    do {
      switch source {
      case .liked:
        pool = library.taste.top
      case .name(let name):
        try await Task.sleep(for: .milliseconds(500))
        let own = PlaylistIdeas.matching(library.taste.known.sorted { $0.title < $1.title }, name: name)
        pool = own
        busy = true
        let found = try await Catalog.find(name)
        try Task.checkCancellation()
        pool = own + found.map(Track.online)
        busy = false
      case .stations(let chosen):
        try await Task.sleep(for: .milliseconds(300))
        busy = true
        let stations = await StationCache.shared.of(chosen)
        try Task.checkCancellation()
        busy = false
        if stations.isEmpty { problem = "Can’t reach the music catalogue." }
        pool = RadioMix.order(stations, chosen: [], hidden: library.discovery.hidden, model: DiscoveryTaste())
      }
    } catch {
      guard !Task.isCancelled else { return }
      busy = false
      problem = error.localizedDescription
    }
  }
}

/// A song that can be added: the row and its + do the same.
struct IdeaRow: View {
  let song: Track
  let add: () -> Void
  var body: some View {
    Button(action: add) {
      HStack(spacing: 12) {
        Cover(track: song, radius: 8).frame(width: 44, height: 44)
        VStack(alignment: .leading, spacing: 3) {
          Text(song.title).font(.body.weight(.medium))
          Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
        }.lineLimit(1)
        Spacer(minLength: 5)
        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.pink)
      }.contentShape(.rect)
    }.buttonStyle(.plain).accessibilityHint("Add")
  }
}

struct NewPlaylist: View {
  @ObservedObject var store: PlaylistStore
  @ObservedObject var library: Library
  @State var list: Playlist
  @StateObject private var ideas = Ideas()

  private var proposal: String {
    PlaylistIdeas.proposal(list.tracks, hour: Calendar.current.component(.hour, from: Date()))
  }
  private var source: PlaylistIdeas.Source { PlaylistIdeas.source(chosen: list.tracks, name: list.name) }

  private let air = EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)

  private func create() {
    if list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { list.name = proposal }
    if store.save(list) { store.sheet = list.tracks.isEmpty ? .add(list.id) : nil }
  }

  var body: some View {
    let shown = PlaylistIdeas.pick(ideas.pool, chosen: list.tracks, hidden: library.discovery.hidden)
    List {
      Section {
        TextField("Playlist name", text: $list.name, prompt: Text(proposal))
      }
      if !list.tracks.isEmpty {
        Section(list.countText) {
          ForEach(list.tracks) { song in
            HStack(spacing: 12) {
              Cover(track: song, radius: 8).frame(width: 44, height: 44)
              VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.body.weight(.medium))
                Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
              }.lineLimit(1)
              Spacer(minLength: 5)
              Button("Remove", systemImage: "minus.circle") { list.tracks.removeAll { $0.id == song.id } }
                .labelStyle(.iconOnly).font(.title3).foregroundStyle(.secondary).buttonStyle(.plain)
            }.listRowInsets(air)
          }.onMove { from, to in list.tracks.move(fromOffsets: from, toOffset: to) }
            .onDelete { offsets in list.tracks.remove(atOffsets: offsets) }
        }
      }
      Section {
        ForEach(shown) { song in IdeaRow(song: song) { list.add([song]) }.listRowInsets(air) }
        if ideas.busy {
          ProgressView().frame(maxWidth: .infinity)
        } else if let problem = ideas.problem {
          Text(problem).foregroundStyle(.secondary)
        } else if shown.isEmpty {
          Text(source == .liked ? "Type a name or a mood, like Rainy Sunday." : "Nothing to suggest yet.")
            .foregroundStyle(.secondary)
        }
      } header: {
        HStack {
          Text("Suggestions")
          Spacer()
          if !shown.isEmpty {
            Button("Add 10 that fit") { list.add(Array(shown.prefix(10))) }
              .font(.subheadline.weight(.semibold)).textCase(nil)
          }
        }
      }
    }.responsiveScroll().scrollDismissesKeyboard(.interactively)
      .task(id: source) { await ideas.load(source, library) }
      .navigationTitle("New playlist").navigationBarTitleDisplayMode(.inline)
      // A Mac has room for the songs and what goes with them.
      .presentationSizing(.page)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Create", action: create).disabled(list.name.count > 80)
        }
      }
  }
}

/// The end of an own playlist: songs that would fit it.
struct GoesWell: View {
  let list: Playlist
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  @State private var pool: [Track] = []
  @State private var passed = Set<String>()
  @State private var round = 0
  @State private var loaded = -1
  @State private var busy = false

  private var shown: [Track] {
    PlaylistIdeas.pick(pool, chosen: list.tracks, hidden: library.discovery.hidden.union(passed), count: 5)
  }

  private func others() {
    passed.formUnion(shown.map(\.id))
    // Three other songs of the list once these run out
    if shown.count < 5 { round += 1 }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Goes well with this").font(.title3.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Others", systemImage: "arrow.clockwise", action: others).font(.subheadline.weight(.semibold))
          .disabled(busy || pool.isEmpty)
      }.frame(minHeight: 44)
      ForEach(shown) { song in
        IdeaRow(song: song) {
          var next = list
          next.add([song])
          store.save(next)
        }
      }
      if busy {
        ProgressView().frame(maxWidth: .infinity)
      } else if shown.isEmpty && loaded == round {
        Text("Nothing to suggest right now.").font(.subheadline).foregroundStyle(.secondary)
      }
    }.padding(.top, 18)
      .task(id: round) {
        guard loaded != round else { return }
        busy = true
        defer { busy = false }
        let stations = await StationCache.shared.of(Array(list.tracks.filter { !$0.episode }.shuffled().prefix(3)))
        guard !Task.isCancelled else { return }
        pool = RadioMix.order(stations, chosen: list.tracks, hidden: library.discovery.hidden, model: DiscoveryTaste())
        loaded = round
      }
  }
}
