#if targetEnvironment(macCatalyst)
import SwiftUI

struct MacWorkspace<Side: View, Content: View>: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  @Binding var showQueue: Bool
  @ViewBuilder var side: () -> Side
  @ViewBuilder var content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    GeometryReader { area in
      let wide = area.size.width >= 880
      // Three columns: your music, the page, the queue
      let roomy = area.size.width >= 1180
      let column: CGFloat = roomy ? 236 : 0
      let panel = showQueue && wide && library.current != nil
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          if roomy {
            side().frame(width: column).padding(.top, PageScroll.clearance).padding(.leading, 14)
          }
          content().environment(\.sidebar, roomy).frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.leading, 14).padding(.trailing, panel ? 13 : 14)
          if panel {
            QueuePane(library: library, player: player, visible: true)
              .padding(.horizontal, 16).padding(.top, 5)
              .frame(width: min(415, max(324, (area.size.width - column) * 0.345)))
              .glassEffect(.regular, in: .rect(cornerRadius: 25))
              .padding(.top, PageScroll.clearance).padding(.trailing, 14)
              .transition(.move(edge: .trailing).combined(with: .opacity))
          }
        }
        if let track = library.current {
          MacPlayerBar(library: library, player: player, track: track, width: area.size.width,
                       expanded: $expanded, showQueue: $showQueue)
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
      }
      .background {
        AlbumWash(track: library.current, immersive: true)
          .overlay(.black.opacity(0.52)).ignoresSafeArea()
      }
      .animation(reduced ? nil : .smooth(duration: 0.24), value: panel)
    }
    .ignoresSafeArea(.container, edges: .top)
  }
}

private struct MacPlayerBar: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  let track: Track
  let width: CGFloat
  @Binding var expanded: Bool
  @Binding var showQueue: Bool

  private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 34, height: 40)
        .contentShape(.rect)
    }.help(label).accessibilityLabel(label)
  }

  var body: some View {
    HStack(spacing: width > 800 ? 12 : 5) {
      Button { expanded = true } label: {
        HStack(spacing: 11) {
          Cover(track: track, radius: 10).frame(width: 46, height: 46)
          VStack(alignment: .leading, spacing: 4) {
            Text(track.title).font(.system(size: 15, weight: .semibold))
            Text(library.byline(track)).font(.system(size: 13)).foregroundStyle(.secondary)
          }.lineLimit(1)
          Spacer(minLength: 0)
        }.contentShape(.rect)
      }.help("Now Playing  ⌘L")
        .frame(maxWidth: width >= 650 ? min(310, width * 0.23) : .infinity)
      if width >= 520 { FavouriteButton(track, library: library, compact: true) }
      if width >= 640 { DislikeButton(library: library, song: track, compact: true) }
      HStack(spacing: 7) {
        control("backward.fill", "Previous") { Task { await library.skip(-1) } }
        Button { Task { await library.toggle() } } label: {
          ZStack {
            Circle().fill(.white)
            if library.buffering {
              ProgressView().controlSize(.small).tint(.black)
            } else {
              Image(systemName: library.playing ? "pause.fill" : "play.fill")
                .font(.system(size: 19, weight: .bold)).foregroundStyle(.black)
                .offset(x: library.playing ? 0 : 1)
            }
          }.frame(width: 42, height: 42)
        }.accessibilityLabel(library.playing ? "Pause" : "Play")
        control("forward.fill", "Next") { Task { await library.skip(1) } }
      }
      if width >= 650 {
        TimelineView(.animation(minimumInterval: 0.2, paused: !library.playing || library.buffering || expanded)) { moment in
          PlaybackRail(library: library, playing: false, buffering: library.buffering, tick: moment.date)
        }.padding(.horizontal, 6).frame(maxWidth: .infinity)
      }
      if width >= 965, library.remoteTrack != nil || player.television != nil {
        PlaybackVolume(library: library).frame(width: min(188, width * 0.16))
      }
      if width >= 880 {
        control("list.bullet", showQueue ? "Hide queue" : "Show queue") { showQueue.toggle() }
          .foregroundStyle(showQueue ? Color.pink : Color.white)
      }
      control("arrow.up.left.and.arrow.down.right", "Expand player") { expanded = true }
    }
    .buttonStyle(TouchFeedback(scale: 0.95)).padding(.horizontal, 14).frame(height: 72)
    .foregroundStyle(.white).environment(\.colorScheme, .dark).tint(.white)
    .glassEffect(.regular.tint(.black.opacity(0.26)), in: .rect(cornerRadius: 24))
  }
}
#endif
