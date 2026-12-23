import SwiftUI

struct PlayerPresentation: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  @Environment(\.accessibilityReduceMotion) var reduced
  @GestureState private var translation: CGFloat = 0

  var body: some View {
    GeometryReader { area in
      let travel = area.size.height + area.safeAreaInsets.bottom + area.safeAreaInsets.top
      let easing: Animation =
        reduced ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.28)
      let dismissGesture = DragGesture(minimumDistance: 12)
        .updating($translation) { value, offset, _ in
          if value.startLocation.y < 82 && value.translation.height > abs(value.translation.width) {
            offset = max(0, value.translation.height)
          }
        }
        .onEnded { v in
          if v.startLocation.y < 82 && v.translation.height > abs(v.translation.width)
            && (v.translation.height > 100 || v.predictedEndTranslation.height > 220)
          {
            expanded = false
          }
        }
      ZStack(alignment: .top) {
        Color.black.opacity(expanded ? max(0, 0.6 - translation / travel) : 0)
          .ignoresSafeArea().animation(easing, value: expanded)
        NowPlaying(library: library, player: player, expanded: $expanded)
          .frame(width: area.size.width, height: area.size.height)
          .padding(.bottom, area.safeAreaInsets.bottom)
          .background { AlbumWash(track: library.current, immersive: true) }
          .clipShape(UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34))
          .offset(y: reduced ? 0 : expanded ? translation : travel)
          .opacity(!expanded ? 0 : 1)
          .animation(easing, value: expanded)
          .animation(translation == 0 ? easing : nil, value: translation)
      }
      .simultaneousGesture(dismissGesture)
    }
    .allowsHitTesting(expanded)
    .accessibilityHidden(!expanded)
  }
}
