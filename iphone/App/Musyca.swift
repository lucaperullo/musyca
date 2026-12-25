import SwiftUI
import UniformTypeIdentifiers

@main
struct MusycaApp: App {
  @StateObject private var library = Library()
  #if !targetEnvironment(macCatalyst)
  @UIApplicationDelegateAdaptor(Turning.self) private var turning
  #endif
  #if targetEnvironment(macCatalyst)
  @State private var shortcut: MacAction?
  /// A text field is being written in
  @State private var typing = false
  #endif
  var body: some Scene {
    WindowGroup {
      WithOpening(library: library) {
        #if targetEnvironment(macCatalyst)
        MusicView(shortcut: $shortcut, library: library, player: library.player).tint(.pink)
          .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in typing = true }
          .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in typing = false }
        #else
        MusicView(library: library, player: library.player).tint(.pink)
        #endif
      }
    }
    #if targetEnvironment(macCatalyst)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") { shortcut = .settings }.keyboardShortcut(",")
      }
      CommandMenu("Music") {
        Button("Play or Pause") { Task { await library.toggle() } }
          // Space, as in Apple Music, unless it is needed to write
          .keyboardShortcut(.space, modifiers: typing ? [.command, .shift] : []).disabled(!library.canPlay)
        Button("Previous") { Task { await library.skip(-1) } }
          .keyboardShortcut(.leftArrow).disabled(library.current == nil || typing)
        Button("Next") { Task { await library.skip(1) } }
          .keyboardShortcut(.rightArrow).disabled(library.current == nil || typing)
        Divider()
        Button("Now Playing") { shortcut = .player }.keyboardShortcut("l").disabled(library.current == nil)
        Button("Library") { shortcut = .tab(0) }.keyboardShortcut("1")
        Button("Discover") { shortcut = .tab(3) }.keyboardShortcut("2")
        Button("Favourites") { shortcut = .tab(2) }.keyboardShortcut("3")
        Button("Search") { shortcut = .tab(1) }.keyboardShortcut("4")
      }
    }
    #endif
  }
}

#if targetEnvironment(macCatalyst)
enum MacAction: Equatable { case tab(Int), player, settings }
#endif

@MainActor var playbackCheckActive: Bool {
  #if DEVICE_METRICS
    return MotionCheck.enabled
  #elseif DEBUG
    return PlaybackCheck.enabled
  #else
    return false
  #endif
}

/// Puts the opening in front of the app
struct WithOpening<Content: View>: View {
  @ObservedObject var library: Library
  @ViewBuilder let content: Content
  private enum Stage { case playing, loading, done }
  @State private var stage = playbackCheckActive ? Stage.done : .playing
  @State private var first = !UserDefaults.standard.bool(forKey: "openedBefore")

  var body: some View {
    // An overlay, not a sibling: next to the opening, the app kept a gap under the status bar
    Group {
      if stage == .playing {
        Color.clear
      } else {
        content.accessibilityHidden(stage != .done)
      }
    }
    .onChange(of: stage, initial: true) { _, value in
      guard value == .done, !library.opened else { return }
      library.opened = true
      library.offerHome()
      // The player from the net takes seconds to get ready. Now nobody waits for it.
      Task {
        try? await Task.sleep(for: .seconds(1))
        OnlineAudio.warm()
        if let song = library.startsWith { OnlineAudio.likely([song]) }
        try? await Task.sleep(for: .seconds(8))
        await library.lookForUpdate()
      }
    }
    .overlay {
      if stage != .done {
        Opening(
          first: first, ready: library.online || library.notice != nil,
          built: { stage = .loading },
          done: {
            UserDefaults.standard.set(true, forKey: "openedBefore")
            stage = .done
          })
      } else if library.replaying {
        Opening(first: true, ready: true, built: {}, done: { library.replaying = false })
      }
    }
  }
}

struct MusicView: View {
  #if targetEnvironment(macCatalyst)
  @Binding var shortcut: MacAction?
  @AppStorage("showMacQueue") private var showMacQueue = true
  #endif
  private var followServer: Bool {
    #if targetEnvironment(macCatalyst)
    return phase != .background
    #else
    return phase == .active
    #endif
  }
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Environment(\.scenePhase) var phase
  @State private var importing = false
  @Environment(\.accessibilityReduceMotion) var reduced
  @State private var expanded = false
  @State private var settings = false
  @State private var tab = 0
  @State private var path: [LibraryRoute] = []
  private var onlineRefreshDelay: Double { library.online ? 15 : 5 }
  @ViewBuilder private func page(_ id: Int) -> some View {
    switch id {
    case 0:
      NavigationStack(path: $path) {
        LibraryPage(library: library, player: player, expanded: $expanded, importing: $importing)
          .toolbar(.hidden, for: .navigationBar)
          .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .playlists: PlaylistIndex(store: library.playlists)
            case .playlist(let id):
              PlaylistDetail(id: id, library: library, store: library.playlists, expanded: $expanded).id(id)
            case .mix(let id):
              MixDetail(id: id, library: library, mixes: library.mixes, expanded: $expanded).id(id)
            case .shared(let id):
              SharedDetail(id: id, library: library, store: library.playlists, expanded: $expanded).id(id)
            }
          }
      }
    case 3:
      DiscoverPage(
        library: library, player: player, store: library.playlists,
        favourites: library.favourites, expanded: $expanded, tab: $tab, feed: library.discovery)
    case 2:
      FavouriteSongs(
        library: library, player: player, favourites: library.favourites, expanded: $expanded,
        tab: $tab)
    default:
      MusicSearch(library: library, player: player, expanded: $expanded)
    }
  }
  /// Another page, or the open one again: whatever lies over it steps aside.
  private func open(_ id: Int) {
    settings = false
    expanded = false
    tab = id
  }
  private var sections: some View {
    TabView(selection: Binding(get: { tab }, set: open)) {
      Tab("Library", systemImage: "music.note.square.stack.fill", value: 0) { card(0) }
      Tab("Discover", systemImage: "sparkles", value: 3) { card(3) }
      Tab("Favourites", systemImage: "heart.fill", value: 2) { card(2) }
      Tab("Search", systemImage: "magnifyingglass", value: 1) { card(1) }
    }
  }
  #if targetEnvironment(macCatalyst)
  @State private var scrolls = [0: PageScroll(), 1: PageScroll(), 2: PageScroll(), 3: PageScroll()]
  private func card(_ id: Int) -> some View {
    page(id).environment(scrolls[id])
  }
  private var tabs: some View {
    MacWorkspace(library: library, player: player, expanded: $expanded, showQueue: $showMacQueue) {
      MacSidebar(
        library: library, player: player, store: library.playlists, mixes: library.mixes, nearby: library.nearby,
        open: tab == 0 ? path.last : nil
      ) { route in
        open(0)
        path = [route]
      }
    } content: {
      MacCard(scroll: scrolls[tab] ?? PageScroll()) { sections.environment(\.colorScheme, .dark) }
    }
  }
  #else
  private func card(_ id: Int) -> some View { page(id) }
  private var tabs: some View {
    sections.tabViewBottomAccessory(isEnabled: library.current != nil) {
      MiniPlayer(library: library, player: player, expanded: $expanded)
    }
  }
  #endif
  var body: some View {
    tabs
      .environment(\.settingsShown, $settings)
      .background {
        MotionAnchor(
          updating: phase == .active && expanded && library.playing && !library.buffering,
          expanded: expanded, tab: tab)
      }
      .accessibilityHidden(expanded)
      .allowsHitTesting(!expanded)
      .overlay {
        #if targetEnvironment(macCatalyst)
        if expanded && library.current != nil {
          PlayerPresentation(library: library, player: player, expanded: $expanded)
            .transition(reduced ? .opacity : .move(edge: .bottom))
        }
        #else
        if library.current != nil {
          PlayerPresentation(library: library, player: player, expanded: $expanded)
        }
        #endif
      }
      #if targetEnvironment(macCatalyst)
      .animation(reduced ? .easeOut(duration: 0.1) : .smooth(duration: 0.25), value: expanded)
      #endif
      .background { PlaylistSheets(store: library.playlists, library: library) }
      #if targetEnvironment(macCatalyst)
      .overlay {
        ZStack {
          if settings {
            Color.black.opacity(0.42).ignoresSafeArea().onTapGesture { settings = false }.transition(.opacity)
            SettingsPane(library: library, room: library.speakers, hearts: library.favourites) { settings = false }
              .transition(reduced ? .opacity : .scale(scale: 0.955).combined(with: .opacity))
          }
        }.animation(reduced ? .easeOut(duration: 0.1) : .spring(duration: 0.38, bounce: 0.14), value: settings)
      }
      #else
      .sheet(isPresented: $settings) {
        SettingsPane(library: library, room: library.speakers, hearts: library.favourites) { settings = false }
      }
      #endif
      .overlay { StageLayer(library: library) }
      .overlay(alignment: .top) { NoticeLayer(player: player) }
      .onChange(of: library.remoteTrack != nil ? library.status?.voice : nil, initial: true) { _, there in
        library.tellSinger()
        if let there { Singer.shared.heardAtHome(there) }
      }
      .onChange(of: expanded, initial: true) { _, open in player.covered = open }
      .onChange(of: library.choosingTV) { _, wanted in if wanted { settings = true } }
      .onChange(of: library.choosingHome) { _, wanted in if wanted { settings = true } }
      .task(id: followServer) { if followServer { await library.watchForHomes() } }
      .task {
        try? await Task.sleep(for: .seconds(20))
        if !Task.isCancelled && !playbackCheckActive { await library.mixes.makeIfDue(library) }
      }
      .onChange(of: phase) { _, value in
        if value == .active {
          player.wakeTV()
          Task { await library.mixes.makeIfDue(library) }
          if library.opened { Task { await library.lookForUpdate() } }
        }
      }
      .onChange(of: library.current?.id) { _, id in
        if let current = library.current {
          if !playbackCheckActive { library.remember(current) }
          if current.video == nil && library.remoteTrack == nil { library.readLyrics(current) }
        } else {
          expanded = false
        }
      }
      .fileImporter(
        isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true
      ) { result in
        do {
          let urls = try result.get()
          Task { await library.add(urls) }
        } catch { library.problem = error.localizedDescription }
      }
      .onChange(of: library.problem) { _, value in
        if let message = value {
          player.show(
            MusicNotice(title: "Music", detail: message, icon: "exclamationmark.triangle.fill"))
          library.problem = nil
        }
      }
      .onChange(of: player.error) { _, value in
        if let message = value {
          player.show(
            MusicNotice(
              title: "Playback interrupted", detail: message, icon: "exclamationmark.triangle.fill")
          )
          player.error = nil
        }
      }
      #if DEBUG
        .task {
          if await PlaybackCheck.begin(library) { expanded = true }
        }
        .onChange(of: phase) { _, value in PlaybackCheck.log("scene-\(value)") }
        .onReceive(
          NotificationCenter.default.publisher(
            for: UIApplication.protectedDataWillBecomeUnavailableNotification)
        ) { _ in PlaybackCheck.log("lock") }
        .onReceive(
          NotificationCenter.default.publisher(
            for: UIApplication.protectedDataDidBecomeAvailableNotification)
        ) { _ in PlaybackCheck.log("unlock") }
      #endif
      #if DEVICE_METRICS
        .task {
          if MotionCheck.enabled { await MotionCheck.shared.run(library, expanded: $expanded) }
        }
      #endif
      #if targetEnvironment(macCatalyst)
      .onChange(of: shortcut) { _, value in
        switch value {
        case .settings: settings = true
        case .player: if library.current != nil { expanded.toggle() }
        case .tab(let index): open(index)
        case nil: return
        }
        shortcut = nil
      }
      #endif
      .task(id: followServer) { if followServer { await library.listenToRoom() } }
      .task(id: phase) {
        guard phase == .active else { return }
        await library.refresh()
        var last = Date()
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(onlineRefreshDelay))
          if Task.isCancelled { break }
          if Date().timeIntervalSince(last) >= onlineRefreshDelay {
            await library.refresh()
            last = Date()
          }
        }
      }
  }
}
