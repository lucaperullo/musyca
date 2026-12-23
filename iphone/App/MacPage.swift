#if targetEnvironment(macCatalyst)
import SwiftUI

/// How far a page is scrolled. Its card moves up under the tab bar by the same distance.
@Observable @MainActor
final class PageScroll {
  /// Where a page's card begins, clear of the tab bar
  static let clearance: CGFloat = 64
  var offset: CGFloat = 0
  /// Far enough above the window for the round corners to be out of sight
  var top: CGFloat { max(-24, Self.clearance - offset) }
}

private struct Card: Shape {
  let top: CGFloat
  func path(in rect: CGRect) -> Path {
    RoundedRectangle(cornerRadius: 22, style: .continuous)
      .path(in: CGRect(x: rect.minX, y: top, width: rect.width, height: max(0, rect.height - top)))
  }
}

/// The card the open page lies on. At rest it keeps clear of the tab bar. Scrolled, it runs up to the
/// top of the window, and the bar's glass bends what passes under it.
struct MacCard<Pages: View>: View {
  let scroll: PageScroll
  @ViewBuilder let pages: () -> Pages
  var body: some View {
    pages().clipShape(Card(top: scroll.top))
      .background { MacTitle(visible: scroll.offset < 12) }
  }
}

/// The colours behind a page. They start where the card does and follow it up.
struct MacPageWash: ViewModifier {
  let track: Track?
  @Environment(PageScroll.self) private var scroll: PageScroll?
  @State private var last: CGFloat = 0
  func body(content: Content) -> some View {
    content
      .scrollEdgeEffectHidden(true, for: .top)
      .contentMargins(.top, 12, for: .scrollContent)  // the title bar is 52 high
      .onScrollGeometryChange(for: CGFloat.self) { area in
        // Beyond this the card fills the window
        min(PageScroll.clearance + 30, area.contentOffset.y + area.contentInsets.top)
      } action: { _, value in
        last = value
        scroll?.offset = value
      }
      .onAppear { scroll?.offset = last }
      .background {
        GeometryReader { area in
          let place = area.frame(in: .global).minY
          AlbumWash(track: track).frame(height: area.size.height + PageScroll.clearance + 100)
            .offset(y: (scroll?.top ?? PageScroll.clearance) - place)
        }
      }
  }
}

/// The window's name makes room for songs that scroll past it.
private struct MacTitle: UIViewRepresentable {
  let visible: Bool
  func makeUIView(context: Context) -> UIView { UIView() }
  func updateUIView(_ view: UIView, context: Context) {
    DispatchQueue.main.async {
      view.window?.windowScene?.titlebar?.titleVisibility = visible ? .visible : .hidden
    }
  }
}
#endif
