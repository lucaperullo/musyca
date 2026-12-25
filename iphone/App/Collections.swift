import SwiftUI

struct TouchFeedback: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) var reduced
  var scale: CGFloat = 0.965
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduced ? scale : 1)
      .opacity(configuration.isPressed ? 0.70 : 1)
      .hoverEffect(.highlight)
      .animation(
        .easeOut(duration: configuration.isPressed ? 0.10 : 0.16), value: configuration.isPressed)
  }
}

struct GlassIcon: View {
  let icon: String
  var selected = false
  var body: some View {
    Image(systemName: icon)
      .font(.system(size: 18, weight: .semibold))
      .foregroundStyle(selected ? Color.white : Color.primary)
      .frame(width: 44, height: 44)
      .glassEffect(
        selected ? .regular.tint(.pink).interactive() : .regular.interactive(), in: .circle)
  }
}

struct TitleRow<Actions: View>: View {
  let title: String
  @ViewBuilder var actions: () -> Actions
  #if !targetEnvironment(macCatalyst)  // On a Mac, Settings is in the app menu.
  @Environment(\.settingsShown) private var settings
  #endif
  var body: some View {
    HStack(spacing: 10) {
      Text(title).font(.system(.largeTitle, design: .rounded, weight: .bold)).tracking(-1)
        .minimumScaleFactor(0.7).lineLimit(1).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      actions()
      #if !targetEnvironment(macCatalyst)
      // Always the same spot, on all four tabs
      Button { settings.wrappedValue = true } label: { GlassIcon(icon: "gearshape") }
        .buttonStyle(TouchFeedback()).accessibilityLabel("Settings")
      #endif
    }.frame(minHeight: 44).padding(.top, 8).padding(.bottom, 5)
  }
}

extension View {
  /// The buttons of an opened page. On a Mac the system's bar would be cut off by the card the page lies on,
  /// so there they are part of the page's header.
  @ViewBuilder func pageBar<Actions: View>(@ViewBuilder _ actions: @escaping () -> Actions) -> some View {
    #if targetEnvironment(macCatalyst)
    overlay(alignment: .top) { PageBar(actions: actions) }.padding(.top, 14)
    #else
    toolbar { actions() }
    #endif
  }
  /// The system's own bar, where it is used
  func systemBar() -> some View {
    #if targetEnvironment(macCatalyst)
    toolbar(.hidden, for: .navigationBar)
    #else
    toolbar(.visible, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
    #endif
  }
}

#if targetEnvironment(macCatalyst)
private struct PageBar<Actions: View>: View {
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    HStack(spacing: 10) {
      Button("Back", systemImage: "chevron.left") { dismiss() }.keyboardShortcut("[", modifiers: .command)
        .help("Back  ⌘[").accessibilityLabel("Back")
      Spacer()
      actions().menuIndicator(.hidden)
    }.labelStyle(PageBarLabel()).buttonStyle(TouchFeedback())
  }
}

private struct PageBarLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.icon.font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
      .background(.primary.opacity(0.1), in: .circle).contentShape(.circle)
  }
}
#endif

struct SearchBox: View {
  @Binding var query: String
  let hint: String
  var submit: () -> Void = {}
  @FocusState private var focused: Bool
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").font(.body.weight(.medium)).foregroundStyle(.secondary)
      TextField("", text: $query, prompt: Text(hint).foregroundStyle(.secondary))
        .focused($focused)
        .submitLabel(.search)
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .onSubmit { submit() }
      if !query.isEmpty {
        Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
          .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 28, height: 40)
      }
    }.padding(.horizontal, 15).frame(minHeight: 49)
      .background(.primary.opacity(0.076), in: .rect(cornerRadius: 16, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 16).strokeBorder(
          focused ? Color.pink.opacity(0.65) : Color.primary.opacity(0.045), lineWidth: 1)
      }
      .contentShape(.rect).onTapGesture { focused = true }
  }
}

struct PlayActions: View {
  let songs: [Track]
  let start: (Track, [Track]) -> Void
  var body: some View {
    HStack(spacing: 12) {
      Button {
        if let first = songs.first { start(first, songs) }
      } label: {
        Label("Play", systemImage: "play.fill")
          .frame(maxWidth: .infinity, minHeight: 47)
          .foregroundStyle(.white)
          .background(Color(red: 0.94, green: 0.14, blue: 0.31).gradient, in: .capsule)
      }
      Button {
        let shuffled = songs.shuffled()
        if let first = shuffled.first { start(first, shuffled) }
      } label: {
        Label("Shuffle", systemImage: "shuffle")
          .frame(maxWidth: .infinity, minHeight: 47)
          .foregroundStyle(.primary)
          .background(.primary.opacity(0.085), in: .capsule)
      }
    }.font(.body.weight(.semibold)).buttonStyle(TouchFeedback())
    #if targetEnvironment(macCatalyst)
    .frame(maxWidth: 345)
    #endif
    .task(id: songs.first?.id) {
      try? await Task.sleep(for: .milliseconds(600))
      if !Task.isCancelled { OnlineAudio.likely(songs.prefix(2).filter { !$0.saved }.compactMap(\.video)) }
    }
  }
}

struct MusicRow<Trailing: View>: View {
  let song: Track
  let current: Bool
  var playing: Bool = false
  var subtitle: String? = nil
  var onColour = false
  let action: () -> Void
  #if targetEnvironment(macCatalyst)
  @State private var hovered = false
  private let coverSize: CGFloat = 42
  #else
  private let coverSize: CGFloat = 55
  #endif
  @ViewBuilder var trailing: () -> Trailing
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    HStack(spacing: 0) {
      Button(action: action) {
        HStack(spacing: 13) {
          Cover(track: song, radius: 10).frame(width: coverSize, height: coverSize)
            .overlay {
              if current {
                RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.48))
                Image(systemName: playing ? "waveform" : "pause.fill")
                  .font(.title3.bold()).foregroundStyle(.white)
              }
            }
          VStack(alignment: .leading, spacing: 4) {
            Text(song.title).font(.body.weight(.medium)).foregroundStyle(
              current && !onColour ? Color.pink : Color.primary)
            HStack(spacing: 4) {
              if song.saved {
                Image(systemName: "arrow.down.circle.fill").font(.caption2).accessibilityLabel(
                  "On \(Output.phone.rawValue)")
              }
              if song.pending == true {
                Image(systemName: "icloud.and.arrow.up").font(.caption).accessibilityLabel(
                  "Waiting to upload")
              }
              Text(subtitle ?? song.artist).font(.subheadline)
            }.foregroundStyle(onColour ? Color.white.opacity(0.74) : Color.secondary)
          }.lineLimit(1)
          Spacer(minLength: 5)
        }.padding(.vertical, 8).contentShape(.rect)
      }.buttonStyle(TouchFeedback(scale: 0.985))
      #if targetEnvironment(macCatalyst)
      if song.seconds > 0 {
        Text(clockText(song.seconds))
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      #endif
      trailing()
    }
    .songDrag(song)
    #if targetEnvironment(macCatalyst)
    .background {
      RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(hovered ? 0.09 : current ? 0.05 : 0))
        .padding(.horizontal, -7)
    }.onHover { hovered = $0 }
    .task(id: hovered) {
      guard hovered, !song.saved, let video = song.video else { return }
      try? await Task.sleep(for: .milliseconds(250))
      if !Task.isCancelled { OnlineAudio.likely([video]) }
    }
    #endif
  }
}

struct LibraryPage: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  @Binding var importing: Bool
  @Environment(\.sidebar) private var roomy
  @State private var filter = 0
  @State private var showSearch = false
  @State private var query = ""
  var list: [Track] {
    library.tracks.filter {
      (query.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(query))
        && (filter == 0 || (filter == 1 ? $0.saved : $0.remote != nil))
    }
  }

  private func play(_ song: Track, _ group: [Track]) {
    if song.id == library.current?.id {
      expanded = true
      return
    }
    Task { await library.start(song, in: group) }
  }

  private var output: some View {
    Menu {
      ForEach(Output.allCases, id: \.self) { output in
        Button {
          Task { await library.select(output) }
        } label: {
          if library.route == output {
            Label(output.label, systemImage: "checkmark")
          } else {
            Text(output.label)
          }
        }
      }
    } label: {
      HStack(spacing: 7) {
        Circle().fill(library.online ? Color.mint : Color.secondary).frame(width: 7, height: 7)
        Text(library.player.television?.name ?? (library.soundsAtHome ? Output.houseSpeakers : "This \(Output.phone.rawValue)"))
        Image(systemName: "chevron.down").font(.caption2.bold())
      }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        .frame(minHeight: 38).contentShape(.rect)
    }.buttonStyle(TouchFeedback()).accessibilityLabel("Library output")
      .accessibilityValue(library.soundsAtHome ? Output.houseSpeakers : "This \(Output.phone.rawValue)")
  }

  private func row(_ song: Track, group: [Track]) -> some View {
    MusicRow(
      song: song, current: library.current?.id == song.id, playing: library.playing,
      action: { play(song, group) }
    ) {
      FavouriteButton(song, library: library, compact: true)
      Menu {
        QueueActions(track: song, library: library)
        if !song.saved {
          Button("Save on \(Output.phone.rawValue)", systemImage: "arrow.down.circle") {
            Task { await library.save(song) }
          }
        }
        Button("Play on \(Output.phone.rawValue)", systemImage: Output.deviceIcon) {
          Task { await library.start(song, in: group, on: .phone) }
        }
        if library.online && song.remote != nil {
          Button("Play on \(Output.house)", systemImage: "hifispeaker.2.fill") {
            Task { await library.start(song, in: group, on: .home) }
          }
        }
        if song.saved {
          ShareLink(item: song.url) { Label("Share Audio", systemImage: "square.and.arrow.up") }
        }
      } label: {
        Image(systemName: "ellipsis").font(.body.weight(.bold)).frame(width: 40, height: 44)
          .foregroundStyle(.secondary).contentShape(.rect)
      }.buttonStyle(.plain).accessibilityLabel("More options")
    }
  }

  private var songsHeader: some View {
    HStack(spacing: 0) {
      #if targetEnvironment(macCatalyst)
      if showSearch {
        Text("Find a song").font(.title2.bold())
      } else {
        Text("\(list.count) tracks").font(.subheadline).foregroundStyle(.secondary)
          .lineLimit(1).minimumScaleFactor(0.8)
      }
      #else
      Text(["Songs", "Downloaded", "On \(Output.house)"][filter]).font(.title2.bold())
        .accessibilityAddTraits(.isHeader)
      #endif
      Spacer(minLength: 0)
      Button {
        withAnimation(.easeOut(duration: 0.18)) {
          showSearch.toggle()
          query = ""
        }
      } label: {
        Image(systemName: showSearch ? "xmark.circle.fill" : "magnifyingglass")
          .frame(width: 44, height: 44).contentShape(.rect)
      }.accessibilityLabel(showSearch ? "Close search" : "Find a song")
      Menu {
        Picker("Source", selection: $filter) {
          Text("All songs").tag(0)
          Text("Downloaded").tag(1)
          Text(Output.house).tag(2)
        }
      } label: {
        Image(systemName: "line.3.horizontal.decrease").frame(width: 40, height: 44).contentShape(
          .rect
        )
        .foregroundStyle(filter == 0 ? Color.primary : Color.pink)
      }.accessibilityLabel("Filter songs")
    }.font(.body.weight(.semibold)).buttonStyle(TouchFeedback())
  }

  var body: some View {
    let group = list
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        TitleRow(title: "Library") {
          #if targetEnvironment(macCatalyst)
          if !roomy {
            Button {
              library.playlists.sheet = .new([])
            } label: {
              GlassIcon(icon: "text.badge.plus")
            }.help("New playlist").accessibilityLabel("New playlist")
          }
          #endif
          Button {
            importing = true
          } label: {
            GlassIcon(icon: "plus", selected: true)
          }.accessibilityLabel("Add Music").disabled(library.busy != nil)
        }.buttonStyle(TouchFeedback())
        if !roomy {
          HStack(spacing: 12) {
            output
            JoinPill(library: library, nearby: library.nearby)
            if library.remoteTrack != nil { PlayHereButton(library: library, small: true) }
          }.padding(.top, -7)
        }
        if library.online { SpeakerCard(library: library, room: library.speakers, player: player).padding(.top, 5) }
        if let busy = library.busy {
          HStack {
            ProgressView().controlSize(.small)
            Text(busy).lineLimit(1)
          }.font(.footnote).foregroundStyle(.secondary)
        }
        if !showSearch {
          MixShelf(library: library, mixes: library.mixes)
          if !roomy {
            #if targetEnvironment(macCatalyst)
            MacPlaylistShelf(library: library, store: library.playlists)
            #else
            PlaylistShelf(library: library, store: library.playlists)
            #endif
          }
          HouseShelves(store: library.playlists)
        }
        if library.tracks.isEmpty {
          VStack(spacing: 14) {
            Text("Your music, in one place").font(.title2.bold())
            Text(
              "Add audio from Files to keep a copy in Musyca, or find a song in Search."
            )
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Add Music") { importing = true }.foregroundStyle(.pink).font(.headline).frame(
              minHeight: 44
            ).disabled(library.busy != nil)
          }.buttonStyle(TouchFeedback()).frame(maxWidth: .infinity).padding(
            .top, 40
          ).padding(.horizontal, 16)
        } else {
          #if targetEnvironment(macCatalyst)
          HStack(spacing: 12) {
            if !group.isEmpty && !showSearch {
              PlayActions(songs: group) { song, items in
                Task { await library.start(song, in: items) }
              }.frame(maxWidth: 250)
              Spacer(minLength: 0)
            }
            songsHeader
          }.padding(.top, 17).padding(.bottom, 10)
          #else
          songsHeader.padding(.top, showSearch ? 9 : 19).padding(.bottom, 8)
          #endif
          if showSearch { SearchBox(query: $query, hint: "Find in Library").padding(.bottom, 12) }
          if group.isEmpty {
            if !query.isEmpty {
              ContentUnavailableView.search(text: query)
            } else {
              ContentUnavailableView(
                "No songs here", systemImage: "music.note.list",
                description: Text("Choose All songs to see your full library."))
            }
          } else {
            #if !targetEnvironment(macCatalyst)
            PlayActions(songs: group) { song, items in
              Task { await library.start(song, in: items) }
            }.padding(.bottom, 12)
            #endif
            ForEach(group) { song in row(song, group: group) }
          }
        }
      }.padding(.horizontal, 20).padding(.bottom, 26)
    }.responsiveScroll().scrollDismissesKeyboard(.immediately)
      #if targetEnvironment(macCatalyst)
      .pageWash(library.current ?? library.tracks.first)
      #else
      .pageWash(library.tracks.first)
      #endif
      .refreshable { await library.refresh() }
      .onAppear { Task { await library.mixes.makeIfDue(library) } }
  }
}


#if targetEnvironment(macCatalyst)
private struct MacPlaylistShelf: View {
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  var body: some View {
    if !store.lists.isEmpty || store.pending || store.lastIssue != nil {
      PlaylistShelf(library: library, store: store)
    }
  }
}
#endif
