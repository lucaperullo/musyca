import SwiftUI
import UIKit

/// Karaoke across the whole screen. On the phone turning it is all it takes; the Mac has a button.
@MainActor
final class Stage: ObservableObject {
  static let shared = Stage()
  @Published private(set) var open = false
  /// A song is there to sing to
  var song = false { didSet { if song != oldValue { changed() } } }
  #if targetEnvironment(macCatalyst)
  func show() { open = true }
  func close() { open = false }
  private func changed() { if !song { open = false } }
  #else
  /// Closed by hand while the phone lies on its side: it stays closed until the phone has been upright.
  private var closed = false
  /// Opened by hand while the phone stands: it stays until the phone has been turned.
  private var asked = false
  private var turned: NSObjectProtocol?

  func begin() {
    guard turned == nil else { return }
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    turned = NotificationCenter.default.addObserver(
      forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { Stage.shared.deviceTurned() } }
  }
  private func deviceTurned() {
    let way = UIDevice.current.orientation
    if way.isPortrait && closed { closed = false; changed() }
    if way.isLandscape && asked { asked = false; changed() }
  }
  private var window: UIWindow? {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
  }
  private func changed() { window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
  /// Which ways the app may turn right now
  func ways(_ window: UIWindow?) -> UIInterfaceOrientationMask {
    if !song || closed { return .portrait }
    if asked { return .landscape }
    // Under a sheet nothing turns.
    if !open && window?.rootViewController?.presentedViewController != nil { return .portrait }
    return .allButUpsideDown
  }
  func turnedTo(landscape: Bool) {
    if open != landscape { open = landscape }
  }
  private func ask(_ way: UIInterfaceOrientationMask) {
    changed()
    window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: way)) { _ in }
  }
  func show() {
    closed = false
    asked = !UIDevice.current.orientation.isLandscape
    ask(.landscapeRight)
  }
  func close() {
    asked = false
    closed = UIDevice.current.orientation.isLandscape
    ask(.portrait)
  }
  #endif
}

#if !targetEnvironment(macCatalyst)
final class Turning: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
    Stage.shared.ways(window)
  }
}

/// Tells the stage when the window lies on its side.
private struct WindowWay: UIViewRepresentable {
  final class Watch: UIView {
    override func layoutSubviews() {
      super.layoutSubviews()
      tell()
    }
    override func didMoveToWindow() { tell() }
    private func tell() {
      guard let scene = window?.windowScene else { return }
      let landscape = scene.effectiveGeometry.interfaceOrientation.isLandscape
      Task { @MainActor in Stage.shared.turnedTo(landscape: landscape) }
    }
  }
  func makeUIView(context: Context) -> Watch {
    let view = Watch()
    view.isUserInteractionEnabled = false
    return view
  }
  func updateUIView(_ view: Watch, context: Context) {}
}
#endif

/// Lies over the whole app and shows the stage when it is open.
struct StageLayer: View {
  @ObservedObject var library: Library
  @ObservedObject private var stage = Stage.shared
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    ZStack {
      #if !targetEnvironment(macCatalyst)
      WindowWay().allowsHitTesting(false).accessibilityHidden(true)
      #endif
      if stage.open, let song = library.current {
        KaraokeStage(library: library, player: library.player, song: song)
          // At once over what is still turning underneath
          .transition(.asymmetric(insertion: .identity, removal: .opacity))
      }
    }
    .animation(.easeOut(duration: reduced ? 0.1 : 0.24), value: stage.open)
    .onChange(of: library.current.map { !$0.episode } ?? false, initial: true) { _, song in stage.song = song }
    .onChange(of: stage.open) { _, open in Singer.shared.stage(open: open) }
    #if !targetEnvironment(macCatalyst)
    .onAppear { stage.begin() }
    #endif
  }
}

struct KaraokeStage: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  let song: Track
  @State private var lines: [[Word]] = []
  @State private var shift = 0.0
  /// The controls step back while one sings.
  @State private var controls = true
  @State private var touched = Date()
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityVoiceOverEnabled) private var spoken

  private var shown: Bool { controls || spoken || !library.playing }
  #if targetEnvironment(macCatalyst)
  private static let edges = EdgeInsets(top: 26, leading: 44, bottom: 26, trailing: 44)
  #else
  private static let edges = EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0)
  #endif

  var body: some View {
    // Inside what the camera and the corners leave free
    GeometryReader { area in
      ZStack {
        HStack(spacing: 22) {
          words(tall: area.size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, shown ? 54 : 0).padding(.bottom, shown ? 46 : 0)
          if library.singerCanBeTurnedDown {
            SingerControl(height: min(260, area.size.height * 0.56))
          }
        }
        VStack(spacing: 0) {
          heading
          Spacer()
          controlBar
        }
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
      }
      .animation(.easeInOut(duration: reduced ? 0.1 : 0.3), value: shown)
    }
    .padding(Self.edges)
    .background {
      ZStack {
        AlbumWash(track: song, immersive: true)
        Color.black.opacity(0.22)
      }.ignoresSafeArea()
    }
    .contentShape(.rect)
    .onTapGesture {
      controls.toggle()
      touched = Date()
    }
    .tint(.white).foregroundStyle(.white).environment(\.colorScheme, .dark)
    #if !targetEnvironment(macCatalyst)
    .statusBarHidden().persistentSystemOverlays(.hidden)
    #endif
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { Stage.shared.close() }
    .onAppear {
      Singer.shared.lyrics(shown: true)
      UIApplication.shared.isIdleTimerDisabled = true
    }
    .onDisappear {
      Singer.shared.lyrics(shown: false)
      UIApplication.shared.isIdleTimerDisabled = false
    }
    .onChange(of: library.words, initial: true) { _, value in
      lines = Timing.lines(value ?? [], stable: library.remoteTrack != nil)
    }
    .onChange(of: library.lyricShiftKey(song), initial: true) { _, key in
      shift = library.remoteTrack == nil ? UserDefaults.standard.double(forKey: key) : 0
    }
    .task(id: touched) {
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { controls = false }
    }
  }

  @ViewBuilder private func words(tall: CGFloat) -> some View {
    if let text = library.untimed, text != "Instrumental" {
      ScrollView {
        Text(text).font(.system(size: 30, weight: .bold, design: .rounded)).lineSpacing(10)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, tall * 0.34)
      }.scrollIndicators(.hidden)
    } else if !lines.isEmpty && library.untimed == nil {
      SingAlong(
        lines: lines, active: true, paused: !library.playing || library.buffering,
        clock: { max(0, library.lyricClock + shift) },
        seek: { value in Task { await library.seek(max(0, value - shift)) } }, loop: nil
      )
      .environment(\.lyricScale, min(1.75, max(1.3, tall / 300)))
      // The dots have their own place above the words.
      .padding(.top, 26)
      .overlay(alignment: .topLeading) {
        CountIn(lines: lines, paused: !library.playing || library.buffering) { library.lyricClock + shift }
          .padding(.top, 6)
      }
    } else if library.fetchingLyrics {
      ProgressView("Finding lyrics…").controlSize(.large)
    } else {
      VStack(spacing: 10) {
        Cover(track: song, radius: 18, large: true).frame(width: tall * 0.42, height: tall * 0.42)
        Text(library.untimed == "Instrumental" ? "Instrumental" : "No lyrics for this song").font(.headline)
      }
    }
  }

  private var heading: some View {
    HStack(spacing: 12) {
      Cover(track: song, radius: 9, large: false).frame(width: 44, height: 44)
      VStack(alignment: .leading, spacing: 1) {
        Text(song.title).font(.headline)
        Text(library.byline(song)).font(.subheadline).foregroundStyle(.white.opacity(0.72))
      }.lineLimit(1)
      Spacer(minLength: 20)
      Button { Stage.shared.close() } label: {
        Image(systemName: "xmark").font(.body.weight(.bold)).frame(width: 40, height: 40)
          .glassEffect(.regular.interactive(), in: .circle).frame(width: 46, height: 46)
      }.buttonStyle(.plain).accessibilityLabel("Close karaoke").keyboardShortcut(.cancelAction)
    }
  }

  private var controlBar: some View {
    HStack(spacing: 18) {
      button("backward.fill", "Previous") { await library.skip(-1) }
      button(library.playing ? "pause.fill" : "play.fill", library.playing ? "Pause" : "Play", size: 27) { await library.toggle() }
      button("forward.fill", "Next") { await library.skip(1) }
      PlaybackRail(library: library, playing: library.playing, buffering: library.buffering).id(song.id)
    }
  }
  private func button(_ icon: String, _ name: String, size: CGFloat = 21, act: @escaping () async -> Void) -> some View {
    Button {
      touched = Date()
      Task { await act() }
    } label: {
      Image(systemName: icon).font(.system(size: size, weight: .semibold))
        .contentTransition(.symbolEffect(.replace)).frame(width: 46, height: 46).contentShape(.rect)
    }.buttonStyle(TouchFeedback(scale: 0.92)).accessibilityLabel(name)
  }
}

/// Three dots that go out before the singing begins, after a while without words.
private struct CountIn: View {
  let lines: [[Word]]
  let paused: Bool
  let clock: () -> Double

  private func left(_ now: Double) -> Double? {
    guard let next = lines.first(where: { ($0.first?.start ?? 0) > now }), let start = next.first?.start, start - now < 4 else { return nil }
    let last = lines.last(where: { ($0.last?.end ?? 0) <= now })?.last?.end ?? 0
    let singing = lines.contains { ($0.first?.start ?? 0) <= now && ($0.last?.end ?? 0) > now }
    return !singing && start - last > 5 ? start - now : nil
  }

  var body: some View {
    FrameContent(paused: paused) {
      let time = left(clock())
      HStack(spacing: 10) {
        ForEach(0..<3, id: \.self) { i in
          Circle().fill(.white).frame(width: 13, height: 13)
            .opacity(min(1, max(0.18, (time ?? 0) - Double(2 - i))))
        }
      }
      .opacity(time == nil ? 0 : 1)
    }
    .accessibilityHidden(true).allowsHitTesting(false)
  }
}

private struct LyricScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
  /// How much larger than in the player the lyrics are drawn
  var lyricScale: CGFloat {
    get { self[LyricScaleKey.self] }
    set { self[LyricScaleKey.self] = newValue }
  }
}

extension Library {
  func lyricShiftKey(_ song: Track) -> String {
    (words?.contains(where: { $0.matched == true }) == true ? "vocalShift." : "lyricAdjustment.")
      + (remoteTrack == nil ? player.outputKind : "server") + "." + song.id
  }
  var lyricClock: Double {
    if remoteTrack != nil || current?.video == nil { return elapsed }
    return player.lyricPosition - player.lyricLatency
  }
}
