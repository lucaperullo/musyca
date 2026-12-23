import SwiftUI

struct MiniPlayer: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  var body: some View {
    if let song = library.current {
      HStack(spacing: 0) {
        Button {
          expanded = true
        } label: {
          HStack(spacing: 11) {
            Cover(track: song, radius: 8).frame(width: 40, height: 40)
              .overlay {
                if library.buffering && song.video != nil {
                  Image(systemName: "ellipsis").font(.caption.bold()).foregroundStyle(.white)
                    .padding(5).background(
                      .black.opacity(0.55), in: .circle)
                }
              }
            VStack(alignment: .leading, spacing: 2) {
              Text(song.title).font(.subheadline.weight(.semibold))
              Text(library.byline(song)).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).id(song.id).transition(.opacity)
            Spacer(minLength: 2)
          }.contentShape(.rect).animation(.easeOut(duration: 0.18), value: song.id)
        }.buttonStyle(TouchFeedback(scale: 0.985)).accessibilityHint("Open Now Playing")
        FavouriteButton(song, library: library, compact: true)
        Button {
          Task { await library.toggle() }
        } label: {
          Image(systemName: library.playing ? "pause.fill" : "play.fill")
            .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44)
        }.accessibilityLabel(library.playing ? "Pause" : "Play")
        Button {
          Task { await library.skip(1) }
        } label: {
          Image(systemName: "forward.fill").frame(width: 44, height: 44)
        }.accessibilityLabel("Next")
      }.buttonStyle(TouchFeedback(scale: 0.92)).font(.title3).padding(.leading, 12).padding(
        .trailing, 8
      )

    }
  }
}
