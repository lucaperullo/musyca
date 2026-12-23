import SwiftUI
import UIKit

/// A passive scene preference covers native scrolling and transitions. Request
/// continuous presentation only while something visible actually moves.
@MainActor
final class DisplayPacing {
  static let shared = DisplayPacing()
  #if targetEnvironment(macCatalyst)
  private var link: CADisplayLink?
  @objc private func frame(_ sender: CADisplayLink) {
    if playback { FrameSignal.shared.time = sender.targetTimestamp }
  }
  #else
  private var link: UIUpdateLink?
  #endif
  private var activeScrolls = Set<UUID>()
  private var playback = false
  private var pulseUntil = 0.0
  private var settling: Task<Void, Never>?
  private(set) var maximum: Float = 60

  func install(in scene: UIWindowScene) {
    #if targetEnvironment(macCatalyst)
    link?.invalidate()
    let update = CADisplayLink(target: self, selector: #selector(frame(_:)))
    link = update
    update.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
    update.add(to: .main, forMode: .common)
    scene.sizeRestrictions?.minimumSize = CGSize(width: 440, height: 585)
    #else
    link?.isEnabled = false
    maximum = min(120, Float(scene.screen.maximumFramesPerSecond))
    let update = UIUpdateLink(windowScene: scene)
    link = update
    let range = CAFrameRateRange(minimum: maximum, maximum: maximum, preferred: maximum)
    update.preferredFrameRateRange = range
    update.addAction { [weak self] _, info in
      if self?.playback == true { FrameSignal.shared.time = info.modelTime }
    }
    #if DEVICE_METRICS
      if MotionCheck.enabled {
        update.addAction { _, info in MotionCheck.shared.frame(info) }
      }
    #endif
    update.isEnabled = true
    #endif
    refresh()
  }

  func remove() {
    settling?.cancel()
    #if targetEnvironment(macCatalyst)
    link?.invalidate()
    #else
    link?.isEnabled = false
    #endif
    link = nil
    activeScrolls.removeAll()
    playback = false
  }

  func animate() {
    pulseUntil = CACurrentMediaTime() + 0.78
    refresh()
    settling?.cancel()
    settling = Task {
      do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
      refresh()
    }
  }

  func setPlayback(_ value: Bool) {
    playback = value
    refresh()
  }
  func setScroll(_ id: UUID, moving: Bool) {
    if moving { activeScrolls.insert(id) } else { activeScrolls.remove(id) }
    refresh()
  }
  private func refresh() {
    let moving = playback || !activeScrolls.isEmpty || pulseUntil > CACurrentMediaTime()
    #if targetEnvironment(macCatalyst)
    link?.isPaused = !moving
    #else
    link?.requiresContinuousUpdates = moving
    #endif
  }
}

struct MotionAnchor: UIViewRepresentable {
  let updating: Bool
  let expanded: Bool
  let tab: Int
  final class Anchor: UIView {
    var updating = false
    var lastTab: Int?
    var wasExpanded: Bool?
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let scene = window?.windowScene {
        DisplayPacing.shared.install(in: scene)
        DisplayPacing.shared.setPlayback(updating)
      } else {
        DisplayPacing.shared.remove()
      }
    }
  }
  func makeUIView(context: Context) -> Anchor {
    let v = Anchor()
    v.isUserInteractionEnabled = false
    return v
  }
  func updateUIView(_ uiView: Anchor, context: Context) {
    if uiView.wasExpanded != expanded || uiView.lastTab != tab {
      DisplayPacing.shared.animate()
      uiView.wasExpanded = expanded
      uiView.lastTab = tab
    }
    if uiView.updating != updating {
      uiView.updating = updating
      DisplayPacing.shared.setPlayback(updating)
    }
  }
}

private struct ResponsiveScroll: ViewModifier {
  @State private var key = UUID()
  func body(content: Content) -> some View {
    content.onScrollPhaseChange { _, phase in
      DisplayPacing.shared.setScroll(key, moving: phase.isScrolling)
    }.onDisappear { DisplayPacing.shared.setScroll(key, moving: false) }
  }
}
extension View {
  func responsiveScroll() -> some View { modifier(ResponsiveScroll()) }
}

@Observable @MainActor
private final class FrameSignal {
  static let shared = FrameSignal()
  var time: Double = 0
}

// Scope display updates to the moving glyphs and playhead, not the entire player.
struct FrameContent<Content: View>: View {
  let paused: Bool
  @ViewBuilder let content: () -> Content
  var body: some View {
    let _ = paused ? 0 : FrameSignal.shared.time
    content()
  }
}
