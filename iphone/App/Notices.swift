import SwiftUI

struct MusicNotice: Identifiable {
  /// Something went wrong: its detail may take two lines
  static let warning = "exclamationmark.triangle.fill"
  let id = UUID()
  let title: String
  var detail = ""
  var icon = "checkmark"
  var cover: Track? = nil
  var action: String? = nil
  var run: (() -> Void)? = nil
}

struct NoticeLayer: View {
  @ObservedObject var player: Player
  @Environment(\.accessibilityReduceMotion) var reduced
  @GestureState private var offset: CGFloat = 0
  var body: some View {
    ZStack(alignment: .top) {
      if let item = player.musicNotice {
        HStack(spacing: 11) {
          if let song = item.cover {
            Cover(track: song, radius: 12).frame(width: 42, height: 42)
          } else {
            Image(systemName: item.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(
              .white
            )
            .frame(width: 40, height: 40).background(Color.pink.gradient, in: Circle())
          }
          VStack(alignment: .leading, spacing: 3) {
            Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            if !item.detail.isEmpty {
              Text(item.detail).font(.system(size: 13)).foregroundStyle(.secondary)
                .lineLimit(item.icon == MusicNotice.warning ? 2 : 1)
            }
          }
          Spacer(minLength: 0)
          if let action = item.action {
            Button(action) {
              player.dismissNotice()
              item.run?()
            }.font(.subheadline.bold()).buttonStyle(.plain)
              .padding(.horizontal, 13).frame(height: 36).background(
                .primary.opacity(0.13), in: .capsule)
          } else {
            Button("Dismiss", systemImage: "xmark") { player.dismissNotice() }
              .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
              .frame(width: 36, height: 38)
          }
        }
        .padding(.horizontal, 12).frame(minHeight: 66)
        .foregroundStyle(.white)
        .background(.black.opacity(0.38), in: .rect(cornerRadius: 29, style: .continuous))
        .glassEffect(
          .regular.tint(Color.black.opacity(0.26)), in: .rect(cornerRadius: 29, style: .continuous)
        )
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.19), radius: 14, y: 7)
        .padding(.horizontal, 16).padding(.top, 10)
        .offset(y: offset)
        .gesture(
          DragGesture(minimumDistance: 12).updating($offset) { v, o, _ in
            o = min(0, v.translation.height)
          }.onEnded { v in
            if v.predictedEndTranslation.height < -35 { player.dismissNotice() }
          }
        )
        .id(item.id)
        .transition(reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
      }
    }.animation(
      reduced ? .linear(duration: 0.1) : .spring(duration: 0.39, bounce: 0.16),
      value: player.musicNotice?.id)
  }
}
