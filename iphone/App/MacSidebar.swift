import SwiftUI

/// Songs on their way to a playlist. The drag carries only a name for one.
enum SongDrag {
  nonisolated(unsafe) private static var held: [String: Track] = [:]
  static func take(_ song: Track) -> String {
    held[song.id] = song
    return "song:" + song.id
  }
  static func songs(_ items: [String]) -> [Track] {
    items.compactMap { $0.hasPrefix("song:") ? held[String($0.dropFirst(5))] : nil }
  }
}

extension View {
  /// On a Mac a song can be dragged onto a playlist.
  @ViewBuilder func songDrag(_ song: Track) -> some View {
    #if targetEnvironment(macCatalyst)
    draggable(SongDrag.take(song))
    #else
    self
    #endif
  }
}

#if targetEnvironment(macCatalyst)
/// The window's own column: the playlists, the mixes, and where the sound comes out.
struct MacSidebar: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @ObservedObject var store: PlaylistStore
  @ObservedObject var mixes: MixStore
  @ObservedObject var nearby: Nearby
  let open: LibraryRoute?
  let go: (LibraryRoute) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          HStack {
            Button { go(.playlists) } label: { heading("Playlists") }
              .buttonStyle(.plain).accessibilityAddTraits(.isHeader)
            Spacer()
            NewButton { store.sheet = .new($0) }
          }.padding(.leading, 6)
          ForEach(store.lists) { list in
            SidebarRow(
              list: list, detail: list.countText, marked: open == .playlist(list.id),
              action: { go(.playlist(list.id)) }
            ) { add($0, to: list.id) }
            .contextMenu {
              Button("Add songs", systemImage: "plus") { store.sheet = .add(list.id) }
              Button("Edit playlist", systemImage: "pencil") { store.sheet = .edit(list.id) }
            }
          }
          if store.lists.isEmpty {
            Text("Your playlists stay here. Drop a song on + to start one.").font(.caption).foregroundStyle(.secondary)
              .padding(.horizontal, 6)
          }
          ForEach(store.members) { member in
            heading("From \(member.name)").lineLimit(1).padding(EdgeInsets(top: 16, leading: 6, bottom: 6, trailing: 0))
              .accessibilityAddTraits(.isHeader)
            ForEach(member.all) { list in
              SidebarRow(
                list: list, detail: list.countText, marked: open == .shared(list.id), action: { go(.shared(list.id)) })
            }
          }
          if library.hasMixes {
            heading("Made for you").padding(EdgeInsets(top: 16, leading: 6, bottom: 6, trailing: 0))
              .accessibilityAddTraits(.isHeader)
            ForEach(mixes.mixes) { mix in
              SidebarRow(
                list: library.face(mix), detail: library.shown(mix).countText, marked: open == .mix(mix.id),
                action: { go(.mix(mix.id)) })
            }
          }
        }.padding(.horizontal, 8).padding(.vertical, 10)
      }.responsiveScroll().scrollIndicators(.hidden)
      outputCard.padding(.vertical, 8)
    }
    .foregroundStyle(.white)
  }

  private func heading(_ title: String) -> some View {
    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.74))
  }

  private func add(_ songs: [Track], to id: UUID) {
    guard var list = store.list(id) else { return }
    let before = list.tracks.count
    list.add(songs)
    if list.tracks.count == before {
      player.show(MusicNotice(title: "Already in \(list.name)", icon: "music.note.list"))
    } else if store.save(list) {
      player.show(MusicNotice(title: "Added to \(list.name)", detail: songs.first?.title ?? "", icon: "checkmark"))
    }
  }

  private var outputCard: some View {
    let atHome = library.soundsAtHome
    return VStack(alignment: .leading, spacing: 8) {
      Menu {
        ForEach(Output.allCases, id: \.self) { output in
          Button {
            Task { await library.select(output) }
          } label: {
            if library.route == output { Label(output.label, systemImage: "checkmark") } else { Text(output.label) }
          }
        }
        Divider()
        if let tv = player.television {
          Button("Disconnect \(tv.name)", systemImage: "xmark.circle") { player.leaveTV() }
        } else {
          Button("Play on a TV…", systemImage: "tv") { library.choosingTV = true }
        }
      } label: {
        HStack(spacing: 10) {
          Image(systemName: player.television != nil ? "tv.fill" : atHome ? "hifispeaker.2.fill" : Output.deviceIcon)
            .font(.system(size: 15, weight: .semibold)).frame(width: 32, height: 32)
            .background(.white.opacity(0.1), in: .circle)
          VStack(alignment: .leading, spacing: 2) {
            Text("Plays on").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(player.television?.name ?? (atHome ? library.homeName : "This \(Output.phone.rawValue)"))
              .font(.system(size: 13, weight: .semibold))
          }.lineLimit(1)
          Spacer(minLength: 0)
          Image(systemName: "chevron.up.chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
        }.contentShape(.rect)
      }.buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Sound output")
      if library.remoteTrack != nil { PlayHereButton(library: library) }
      JoinPill(library: library, nearby: nearby)
    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background(.white.opacity(0.06), in: .rect(cornerRadius: 18, style: .continuous))
  }
}

private struct SidebarRow: View {
  let list: Playlist
  let detail: String
  let marked: Bool
  let action: () -> Void
  var drop: (([Track]) -> Void)? = nil
  @State private var lit = false
  @State private var hovered = false

  private var row: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        PlaylistCover(list: list, radius: 7).frame(width: 38, height: 38)
        VStack(alignment: .leading, spacing: 2) {
          Text(list.name).font(.system(size: 14, weight: .semibold))
          Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.74))
        }.lineLimit(1)
        Spacer(minLength: 0)
      }.padding(5).contentShape(.rect)
        .background(
          lit ? Color.pink.opacity(0.35) : Color.white.opacity(marked ? 0.13 : hovered ? 0.07 : 0),
          in: .rect(cornerRadius: 11, style: .continuous))
    }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityAddTraits(marked ? .isSelected : [])
  }

  var body: some View {
    if let drop {
      row.dropDestination(for: String.self) { items, _ in
        let songs = SongDrag.songs(items)
        guard !songs.isEmpty else { return false }
        drop(songs)
        return true
      } isTargeted: { lit = $0 }
    } else {
      row
    }
  }
}

/// Opens a new playlist, with the songs that are dropped on it.
private struct NewButton: View {
  let open: ([Track]) -> Void
  @State private var lit = false
  var body: some View {
    Button { open([]) } label: {
      Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
        .frame(width: 32, height: 32).background(Color.pink.opacity(lit ? 0.45 : 0), in: .circle).contentShape(.circle)
    }.buttonStyle(TouchFeedback()).help("New playlist").accessibilityLabel("New playlist")
      .dropDestination(for: String.self) { items, _ in
        let songs = SongDrag.songs(items)
        guard !songs.isEmpty else { return false }
        open(songs)
        return true
      } isTargeted: { lit = $0 }
  }
}
#endif
