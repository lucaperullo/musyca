import SwiftUI

struct PlaylistCover: View {
  let list: Playlist
  var radius: CGFloat = 13
  var body: some View {
    Color.clear.aspectRatio(1, contentMode: .fit)
      .overlay {
        if list.tracks.count >= 4 {
          Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            ForEach(0..<2, id: \.self) { i in
              GridRow {
                ForEach(0..<2, id: \.self) { j in Cover(track: list.tracks[i * 2 + j], radius: 0) }
              }
            }
          }
        } else if let first = list.tracks.first {
          Cover(track: first, radius: radius)
        } else {
          Rectangle().fill(
            .linearGradient(
              colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
          Image(systemName: "music.note.list").resizable().scaledToFit().scaleEffect(0.42)
            .foregroundStyle(.white)
        }
      }.clipShape(.rect(cornerRadius: radius, style: .continuous))
  }
}

struct PlaylistShelf: View {
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  var body: some View {
    HStack {
      NavigationLink(value: LibraryRoute.playlists) {
        HStack(spacing: 6) {
          Text("Playlists").font(.title2.bold())
          Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
        }
      }.buttonStyle(.plain)
      Spacer()
      Button {
        store.sheet = .new([])
      } label: {
        Label("New", systemImage: "plus").font(.subheadline.weight(.semibold))
          .frame(minHeight: 44).contentShape(.rect)
      }.buttonStyle(.plain).foregroundStyle(.tint).accessibilityLabel("New playlist")
    }.padding(.top, 13).padding(.bottom, 8)
    if store.lists.isEmpty {
      Button {
        store.sheet = .new([])
      } label: {
        Label("Create your first playlist", systemImage: "text.badge.plus")
          .font(.headline).frame(maxWidth: .infinity, minHeight: 70)
          .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16))
      }.buttonStyle(TouchFeedback())
    } else {
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(store.lists) { item in
            NavigationLink(value: LibraryRoute.playlist(item.id)) {
              ShelfCard(name: item.name, detail: item.countText + " · " + item.duration) { PlaylistCover(list: item) }
            }.buttonStyle(TouchFeedback()).contextMenu {
              Button("Add songs", systemImage: "plus") { store.sheet = .add(item.id) }
              Button("Edit playlist", systemImage: "pencil") { store.sheet = .edit(item.id) }
            }
          }
        }.scrollTargetLayout()
      }.responsiveScroll().scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent).padding(.horizontal, -20)
    }
    if (store.pending || store.lastIssue != nil) && library.nearby.paired {
      Button {
        Task { await store.sync() }
      } label: {
        Label(
          store.pending ? "Waiting to sync · Retry" : "Offline playlists · Retry",
          systemImage: "arrow.triangle.2.circlepath"
        )
        .font(.caption.weight(.medium)).frame(minHeight: 36)
      }
    }
  }
}

struct PlaylistIndex: View {
  @ObservedObject var store: PlaylistStore
  @State private var query = ""
  private func fits(_ list: Playlist) -> Bool { query.isEmpty || list.name.localizedStandardContains(query) }
  private func row(_ item: Playlist, to route: LibraryRoute) -> some View {
    NavigationLink(value: route) {
      HStack(spacing: 13) {
        PlaylistCover(list: item, radius: 9).frame(width: 64, height: 64)
        VStack(alignment: .leading, spacing: 5) {
          Text(item.name).font(.headline)
          Text(item.countText + " · " + item.duration).font(.subheadline).foregroundStyle(.primary.opacity(0.74))
        }
      }.padding(.vertical, 4)
    }
    #if targetEnvironment(macCatalyst)
    .listRowBackground(Color.clear)
    #endif
  }
  var body: some View {
    List {
      #if targetEnvironment(macCatalyst)
      VStack(spacing: 14) {
        Text("Playlists").font(.system(.title, design: .rounded, weight: .bold)).frame(maxWidth: .infinity, minHeight: 40)
          .pageBar { Button("New playlist", systemImage: "plus") { store.sheet = .new([]) } }
        SearchBox(query: $query, hint: "Find a playlist")
      }.listRowSeparator(.hidden).listRowBackground(Color.clear)
      #endif
      ForEach(store.lists.filter(fits)) { row($0, to: .playlist($0.id)) }
      ForEach(store.members) { member in
        let lists = member.all.filter(fits)
        if !lists.isEmpty {
          Section("From \(member.name)") { ForEach(lists) { row($0, to: .shared($0.id)) } }
        }
      }
    }.listStyle(.plain).responsiveScroll()
      #if targetEnvironment(macCatalyst)
      .scrollContentBackground(.hidden).pageWash(store.lists.first?.tracks.first ?? store.members.first?.all.first?.tracks.first).systemBar()
      #else
      .searchable(text: $query)
      .navigationTitle("Playlists").toolbar(.visible, for: .navigationBar)
      .toolbar { Button("New playlist", systemImage: "plus") { store.sheet = .new([]) } }
      #endif
      .refreshable { await store.sync() }
  }
}

struct PlaylistDetail: View {
  let id: UUID
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  @Binding var expanded: Bool
  @Environment(\.dismiss) private var dismiss
  @State private var confirming = false
  private func start(_ item: Track, _ items: [Track]) {
    Task {
      await library.start(item, in: items)
      if library.current?.id == item.id { expanded = true }
    }
  }
  private func row(_ track: Track, list: Playlist, items: [Track]) -> some View {
    MusicRow(
      song: track, current: library.current?.id == track.id, playing: library.playing,
      action: {
        start(track, items)
      }
    ) {
      if list.picks.contains(track.id) {
        Image(systemName: "sparkles").foregroundStyle(.pink).font(.caption).accessibilityLabel(
          "Discovery")
      }
      FavouriteButton(track, library: library)
    }.contextMenu {
      QueueActions(track: track, library: library)
      Button("Remove from Playlist", systemImage: "minus.circle", role: .destructive) {
        var edited = list
        edited.tracks.removeAll { $0.id == track.id }
        edited.picks.removeAll { $0 == track.id }
        store.save(edited)
      }
    }
  }
  var body: some View {
    Group {
      if let list = store.list(id) {
        let items = library.resolved(list.tracks)
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 8) {
              PlaylistCover(list: list, radius: 20).frame(width: 184, height: 184)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6).padding(.bottom, 10)
              Text(list.name).font(.system(.title, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
              if !list.detail.isEmpty {
                Text(list.detail).font(.subheadline).multilineTextAlignment(.center)
                  .foregroundStyle(.secondary)
              }
              Text(list.countText + " · " + list.duration).font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).pageBar {
              Button("Add songs", systemImage: "plus") { store.sheet = .add(id) }
              Menu {
                Button("Edit playlist", systemImage: "pencil") { store.sheet = .edit(id) }
                Button("Delete playlist", systemImage: "trash", role: .destructive) { confirming = true }
              } label: {
                Label("Playlist options", systemImage: "ellipsis")
              }.accessibilityLabel("Playlist options")
            }.padding(.bottom, 18)
            if !items.isEmpty {
              if library.online && items.count <= 100 {
                Button("Add playlist to home queue", systemImage: "hifispeaker.2") {
                  library.addToRoom(items)
                }.frame(maxWidth: .infinity, minHeight: 42)
              }
              PlayActions(songs: items, start: start).padding(.bottom, 12)
              if !list.picks.isEmpty {
                HStack {
                  Label("\(list.picks.count) discoveries", systemImage: "sparkles").font(
                    .subheadline.weight(.medium))
                  Spacer()
                  Button("Play discoveries") {
                    let picks = items.filter { list.picks.contains($0.id) }
                    if let first = picks.first { start(first, picks) }
                  }.font(.subheadline)
                }.frame(minHeight: 44)
              }
              ForEach(items) { track in row(track, list: list, items: items) }
            }
            Button {
              store.sheet = .add(id)
            } label: {
              Label("Add songs", systemImage: "plus.circle.fill").font(.headline).frame(
                maxWidth: .infinity, minHeight: 54)
            }
            if !list.tracks.isEmpty { GoesWell(list: list, library: library, store: store).id(id) }
          }.padding(.horizontal, 20).padding(.bottom, 30)
        }.responsiveScroll()
          .pageWash(items.first)
          .systemBar()
          .confirmationDialog(
            "Delete this playlist? Your music files will stay in the library.",
            isPresented: $confirming, titleVisibility: .visible
          ) {
            Button("Delete playlist", role: .destructive) {
              store.delete(id)
              if store.list(id) == nil { dismiss() }
            }
          }
      } else {
        ContentUnavailableView("Playlist not found", systemImage: "music.note.list")
      }
    }
  }
}

struct PlaylistSheets: View {
  @ObservedObject var store: PlaylistStore
  @ObservedObject var library: Library
  var body: some View {
    Color.clear.frame(width: 0, height: 0).sheet(item: $store.sheet) { sheet in
      NavigationStack {
        Group {
          switch sheet {
          case .new(let songs):
            NewPlaylist(store: store, library: library, list: Playlist(name: "", tracks: songs))
          case .edit(let id):
            if let list = store.list(id) {
              PlaylistEditor(store: store, list: list)
            }
          case .choose(let song): PlaylistChooser(song: song, store: store, library: library)
          case .add(let id): PlaylistPicker(id: id, library: library, store: store)
          }
        }.toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Close") { store.sheet = nil } }
        }
      }.presentationDragIndicator(.visible)
        .alert(
          "Playlists",
          isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })
        ) {
          Button("OK") {}
        } message: {
          Text(store.error ?? "")
        }
    }
  }
}

struct PlaylistChooser: View {
  let song: Track
  @ObservedObject var store: PlaylistStore
  let library: Library
  var body: some View {
    List {
      NavigationLink {
        NewPlaylist(store: store, library: library, list: Playlist(name: "", tracks: [song]))
      } label: {
        Label("New playlist", systemImage: "plus.circle.fill").foregroundStyle(.pink)
      }
      ForEach(store.lists) { list in
        let present = list.tracks.contains { $0.id == song.id }
        Button {
          var updated = list
          updated.add([song])
          if store.save(updated) { store.sheet = nil }
        } label: {
          HStack {
            PlaylistCover(list: list, radius: 7).frame(width: 47, height: 47)
            Text(list.name).font(.headline)
            Spacer()
            Image(systemName: present ? "checkmark" : "plus").foregroundStyle(.pink)
          }.contentShape(.rect)
        }.buttonStyle(.plain).disabled(present)
      }
    }.responsiveScroll().navigationTitle("Add to Playlist").navigationBarTitleDisplayMode(.inline)
  }
}

struct PlaylistEditor: View {
  @ObservedObject var store: PlaylistStore
  @State var list: Playlist
  var body: some View {
    List {
      Section {
        TextField("Playlist name", text: $list.name)
        TextField("Description", text: $list.detail, axis: .vertical).lineLimit(1...4)
      }
      if !list.tracks.isEmpty {
        Section("Songs") {
          ForEach(list.tracks) { song in
            VStack(alignment: .leading) {
              Text(song.title).font(.headline)
              Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
            }.lineLimit(1)
          }.onMove { from, to in list.tracks.move(fromOffsets: from, toOffset: to) }
            .onDelete { offsets in list.tracks.remove(atOffsets: offsets) }
        }
      }
    }.environment(\.editMode, .constant(.active)).responsiveScroll()
      .navigationTitle("Edit playlist").navigationBarTitleDisplayMode(
        .inline
      )
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let ids = Set(list.tracks.map(\.id))
            list.picks.removeAll { !ids.contains($0) }
            if store.save(list) { store.sheet = nil }
          }.disabled(
            list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || list.name.count > 80 || list.detail.count > 280)
        }
      }
  }
}

struct PlaylistPicker: View {
  let id: UUID
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  @State private var query = ""
  @State private var found: [Track] = []
  @State private var pending: [Track] = []
  @State private var problem: String?
  @State private var busy = false
  private var sources: [Track] {
    var seen = Set<String>()
    return (library.tracks + library.favourites.songs + library.recent).filter {
      seen.insert($0.id).inserted
    }
  }
  var body: some View {
    let local = sources.filter {
      query.isEmpty || ($0.title + " " + $0.artist).localizedStandardContains(query)
    }
    let items = local + found.filter { song in !local.contains { $0.id == song.id } }
    let selected = Set(pending.map(\.id))
    let existing = Set(store.list(id)?.tracks.map(\.id) ?? [])
    List {
      if let problem { Text(problem).foregroundStyle(.secondary) }
      if busy { ProgressView() }
      ForEach(items) { song in
        Button {
          if selected.contains(song.id) {
            pending.removeAll { $0.id == song.id }
          } else {
            pending.append(song)
          }
        } label: {
          HStack(spacing: 12) {
            Cover(track: song).frame(width: 48, height: 48)
            VStack(alignment: .leading) {
              Text(song.title).font(.headline)
              Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer()
            Image(
              systemName: selected.contains(song.id) || existing.contains(song.id)
                ? "checkmark.circle.fill" : "circle"
            ).foregroundStyle(.pink)
          }.contentShape(.rect)
        }.buttonStyle(.plain).disabled(existing.contains(song.id))
      }
    }.responsiveScroll().listStyle(.plain)
      .safeAreaInset(edge: .top) {
        SearchBox(query: $query, hint: "Library, favourites or YouTube Music")
          .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
      }.scrollDismissesKeyboard(.interactively)
      .task(id: query) {
        found = []
        problem = nil
        busy = false
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).count > 1 else { return }
        do {
          try await Task.sleep(for: .milliseconds(420))
          busy = true
          let songs = try await Catalog.find(query)
          try Task.checkCancellation()
          found = songs.map(Track.online)
          busy = false
        } catch {
          if !Task.isCancelled {
            problem = error.localizedDescription
            busy = false
          }
        }
      }
      .navigationTitle("Add songs").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Add (\(pending.count))") {
            guard var list = store.list(id) else { return }
            list.add(pending)
            if store.save(list) { store.sheet = nil }
          }.accessibilityLabel("Add (\(pending.count))").disabled(pending.isEmpty)
        }
      }
  }
}
