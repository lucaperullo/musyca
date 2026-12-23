import MediaPlayer
import SwiftUI

/// "4:07", or "1:10:45" for an episode
func clockText(_ seconds: Double) -> String {
  let n = Int(max(0, seconds))
  if n >= 3600 { return String(format: "%d:%02d:%02d", n / 3600, (n % 3600) / 60, n % 60) }
  return String(format: "%d:%02d", n / 60, n % 60)
}

struct PlaybackRail: View {
  let library: Library
  let playing: Bool
  let buffering: Bool
  /// A new time makes the rail draw itself again, where something else keeps the pace
  var tick: Date? = nil
  @GestureState private var fraction: Double?
  @Environment(\.accessibilityReduceMotion) var reduced
  var body: some View {
    FrameContent(paused: !playing || buffering || fraction != nil) {
      #if DEVICE_METRICS
        let _ = MotionCheck.shared.view("rail")
      #endif
      let length = max(library.duration, 0.01)
      let progress = fraction ?? min(max(library.elapsed / length, 0), 1)
      let value = progress * length
      VStack(spacing: 0) {
        GeometryReader { geo in
          let width = max(geo.size.width, 1)
          let rail = Capsule()
          ZStack(alignment: .leading) {
            rail.fill(.white.opacity(0.24))
            rail.fill(.white.opacity(fraction == nil ? 0.88 : 1))
              .frame(width: max(0, width * progress))
          }.frame(height: fraction == nil ? 5 : 11)
            .animation(reduced ? nil : .smooth(duration: 0.14), value: fraction != nil)
            .frame(width: width, height: 36)
            .contentShape(.rect)
            .gesture(
              DragGesture(minimumDistance: 0)
                .updating($fraction) { v, f, _ in f = min(1, max(0, v.location.x / width)) }
                .onEnded { v in
                  guard library.duration > 0 else { return }
                  let target = min(1, max(0, v.location.x / width)) * length
                  Task { await library.seek(target) }
                })
        }.frame(height: 36)
        HStack {
          Text(clockText(value))
          Spacer()
          Text(library.duration > 0 ? "−" + clockText(length - value) : "–:––")
        }.font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(
          .white.opacity(fraction == nil ? 0.72 : 1)
        )
        .padding(.top, -3)
      }
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Song position")
    .accessibilityValue(clockText(library.elapsed) + " of " + clockText(library.duration))
    .accessibilityAdjustableAction { direction in
      let amount: Double = direction == .increment ? 10 : -10
      Task { await library.seek(min(library.duration, max(0, library.elapsed + amount))) }
    }
  }
}

struct Transport: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    HStack(spacing: 0) {
      if library.remoteTrack == nil {
        SleepControl(player: player)
      }
      Spacer(minLength: 4)
      Button {
        Task { await library.skip(-1) }
      } label: {
        Image(systemName: "backward.fill").font(.system(size: 31, weight: .medium)).frame(
          width: 52, height: 58)
      }.accessibilityLabel("Previous")
      Spacer(minLength: 4)
      Button {
        Task { await library.toggle() }
      } label: {
        ZStack {
          Circle().fill(.white).shadow(color: .black.opacity(0.16), radius: 12, y: 6)
          if library.buffering && library.playing {
            Image(systemName: "ellipsis").font(.title.bold()).foregroundStyle(.black)
              .accessibilityLabel("Buffering")
          } else {
            Image(systemName: library.playing ? "pause.fill" : "play.fill")
              .font(.system(size: 32, weight: .semibold)).foregroundStyle(.black)
              .offset(x: library.playing ? 0 : 2).contentTransition(.symbolEffect(.replace))
          }

        }.frame(width: 74, height: 74)
      }.accessibilityLabel(library.playing ? "Pause" : "Play")
      Spacer(minLength: 4)
      Button {
        Task { await library.skip(1) }
      } label: {
        Image(systemName: "forward.fill").font(.system(size: 31, weight: .medium)).frame(
          width: 52, height: 58)
      }.accessibilityLabel("Next")
      Spacer(minLength: 4)
      if library.remoteTrack == nil {
        Button {
          player.cycleRepeat()
        } label: {
          Image(systemName: player.repeatMode.symbol)
            .font(.system(size: 18, weight: .semibold))
            .frame(width: 44, height: 44)
            .foregroundStyle(.white.opacity(player.repeatMode == .off ? 0.68 : 1))
            .background(.white.opacity(player.repeatMode == .off ? 0 : 0.16), in: .circle)
        }.accessibilityLabel("Repeat").accessibilityValue(player.repeatMode.rawValue)
      }
    }.buttonStyle(TouchFeedback(scale: 0.92)).foregroundStyle(.white)
      .animation(reduced ? nil : .smooth(duration: 0.17), value: library.playing)
  }
}

struct PhoneVolume: UIViewRepresentable {
  static var available: Bool {
    #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
      return false
    #else
      return true
    #endif
  }
  func makeUIView(context: Context) -> MPVolumeView {
    let view = MPVolumeView(frame: .zero)
    view.tintColor = UIColor.white.withAlphaComponent(0.9)
    return view
  }
  func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct PlaybackVolume: View {
  @ObservedObject var library: Library
  /// A TV's volume is the player's to tell
  @ObservedObject private var player: Player
  @State private var value: Double?
  init(library: Library) {
    self.library = library
    player = library.player
  }
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "speaker.fill")
      if let tv = player.television {
        Slider(
          value: Binding(get: { value ?? player.tvVolume }, set: { value = $0 }),
          in: 0...1,
          onEditingChanged: { editing in
            if !editing, let v = value {
              player.setTVVolume(v, done: true)
              value = nil
            }
          }
        ).accessibilityLabel("\(tv.name) volume")
      } else if library.remoteTrack == nil {
        PhoneVolume().frame(height: 27)
      } else {
        Slider(
          value: Binding(get: { value ?? library.status?.gain ?? 1 }, set: { value = $0 }),
          in: 0...1,
          onEditingChanged: { editing in
            if !editing, let v = value {
              Task {
                await library.command("setGain", ["gain": v])
                value = nil
              }
            }
          }
        ).accessibilityLabel("Home volume")
      }
      Image(systemName: "speaker.wave.3.fill")
    }.foregroundStyle(.white.opacity(0.72)).font(.caption).frame(height: 38)
  }
}
