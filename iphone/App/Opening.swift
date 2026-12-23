import AVFAudio
import SwiftUI

/// The launch screen. One groove draws the m, sways like a string while the app loads, then runs
/// out until only its last arch is left, and that arch opens onto the app.
/// The first launch also writes out the name.
struct Opening: View {
  let first: Bool
  /// The app has something to show
  let ready: Bool
  /// The logo is complete, so the app can load behind it without disturbing the motion
  let built: () -> Void
  let done: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.colorScheme) private var scheme
  @State private var clock = OpeningClock()
  @State private var faded = false

  private var dark: Bool {
    #if targetEnvironment(macCatalyst)
    return true
    #else
    return scheme == .dark
    #endif
  }

  var body: some View {
    let art = OpeningArt(first: first, dark: dark)
    Group {
      if reduced {
        Canvas { context, size in art.draw(in: context, size: size, time: .infinity, leave: nil) }
          .opacity(faded ? 0 : 1)
          .task {
            built()
            try? await Task.sleep(for: .seconds(0.7))
            let limit = Date().addingTimeInterval(OpeningArt.patience)
            while !clock.ready, Date() < limit { try? await Task.sleep(for: .milliseconds(50)) }
            withAnimation(.easeOut(duration: 0.25)) { faded = true } completion: { done() }
          }
      } else {
        TimelineView(.animation) { line in
          // Read here, not while drawing: SwiftUI only redraws for values it can see change
          let time = clock.time
          let leave = clock.leave
          Canvas { context, size in
            art.draw(in: context, size: size, time: time, leave: leave)
          }
          .onChange(of: line.date, initial: true) { _, date in
            switch clock.advance(to: date, art: art) {
            case .built: built()
            case .done: done()
            case nil: break
            }
          }
        }
      }
    }
    .ignoresSafeArea()
    .contentShape(.rect)
    .onTapGesture { clock.hurried = true }
    .onChange(of: ready, initial: true) { _, value in clock.ready = value }
    .accessibilityElement()
    .accessibilityLabel("Musyca")
  }
}

/// Keeps the picture in step with the sound. Without sound a slow frame pauses the animation
/// instead of skipping part of it.
@MainActor
final class OpeningClock {
  enum Moment { case built, done }
  private(set) var time = 0.0
  private(set) var leave: Double?
  var ready = false
  var hurried = false
  private var sound: OpeningSound?
  private var last: Date?
  private var isBuilt = false
  private var isDone = false
  private var calm = 0

  func advance(to date: Date, art: OpeningArt) -> Moment? {
    guard let last else {
      sound = OpeningSound(first: art.first)
      sound?.arrive()
      time = -(sound?.delay ?? 0)
      self.last = date
      return nil
    }
    let gap = max(date.timeIntervalSince(last), 0)
    let step = min(gap, 0.1)
    self.last = date
    if let leave {
      let next = leave + step
      self.leave = next + catchUp(from: next, to: sound?.departed, gap: gap)
      guard next >= art.exit, !isDone else { return nil }
      isDone = true
      return .done
    }
    let before = time
    time += step
    time += catchUp(from: time, to: sound?.arrived, gap: gap)
    for beat in art.beats where before < beat && time >= beat { tap() }
    if !isBuilt {
      guard time >= art.settled else { return nil }
      isBuilt = true
      return .built
    }
    // The app is loading behind the logo. Wait until it stops holding up frames
    calm = gap < 0.034 ? calm + 1 : 0
    let shown = time >= art.rest || hurried
    let tired = time >= art.rest + OpeningArt.patience
    guard shown, (ready && (calm >= 8 || time >= art.rest + 1)) || tired else { return nil }
    leave = -(sound?.delay ?? 0)
    sound?.depart()
    return nil
  }

  /// Closes the distance to what is being heard within a tenth of a second
  private func catchUp(from time: Double, to heard: Double?, gap: Double) -> Double {
    guard let heard else { return 0 }
    return (heard - time) * min(1, gap * 9)
  }

  private func tap() {
    #if os(iOS) && !targetEnvironment(macCatalyst)
    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    #endif
  }
}

/// The launch sound: one part while the logo draws, one while it opens. Made by Tools/Brand/sound.py
@MainActor
final class OpeningSound {
  static let setting = "launchSound"
  /// How long the speaker takes to be heard. Mostly matters for Bluetooth
  let delay: Double
  private let arrival: AVAudioPlayer
  private let departure: AVAudioPlayer

  /// Nothing when it is turned off or would play over other audio
  init?(first: Bool) {
    guard UserDefaults.standard.object(forKey: Self.setting) as? Bool ?? true else { return nil }
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    guard !session.isOtherAudioPlaying else { return nil }
    // Follows the silent switch and never stops anyone's music
    try? session.setCategory(.ambient, options: .mixWithOthers)
    #endif
    guard let arrival = Self.player(first ? "ArrivalFirst" : "Arrival"),
      let departure = Self.player("Departure")
    else { return nil }
    self.arrival = arrival
    self.departure = departure
    #if os(iOS)
    delay = min(session.outputLatency + session.ioBufferDuration, 0.3)
    #else
    delay = 0
    #endif
  }

  var arrived: Double? { arrival.isPlaying ? arrival.currentTime - delay : nil }
  var departed: Double? { departure.isPlaying ? departure.currentTime - delay : nil }

  func arrive() { arrival.play() }

  func depart() {
    arrival.setVolume(0.35, fadeDuration: 0.6)
    departure.play()
    // The last bell rings on after the launch screen is gone
    Task {
      try? await Task.sleep(for: .seconds(departure.duration + 0.2))
      arrival.stop()
      departure.stop()
    }
  }

  private static func player(_ name: String) -> AVAudioPlayer? {
    guard let file = Bundle.main.url(forResource: name, withExtension: "caf"),
      let player = try? AVAudioPlayer(contentsOf: file)
    else { return nil }
    player.prepareToPlay()
    return player
  }
}

/// Draws any moment of the opening. Lengths are in the 1024-point space of the logo.
struct OpeningArt {
  let first: Bool
  let dark: Bool

  /// Felt as well as seen, on the first launch
  var beats: [Double] { first ? [Mark.drawn] : [] }
  /// The logo is complete
  var settled: Double { first ? Mark.settledFirst : Mark.settled }
  /// Earliest moment to leave
  var rest: Double { first ? Mark.restFirst : Mark.rest }
  /// How long the groove keeps swaying for an app that is still loading
  static let patience = 2.5
  /// The name goes first, then the groove runs out
  private var lead: Double { first ? Mark.lead : 0 }
  var exit: Double { lead + Mark.leaveTime }

  private typealias Mark = MarkShape
  private let shifts = [Mark.pitch, 0, -Mark.pitch]
  private var lastArch: Double { 512 + 2 * Mark.turn }

  func draw(in canvas: GraphicsContext, size: CGSize, time: Double, leave: Double?) {
    let still = time == .infinity
    let t = still ? 60 : time
    let away = max(0, (leave ?? 0) - lead)
    let opened = pow(clamp((away - Mark.openFrom) / (Mark.leaveTime - Mark.openFrom)), 2)

    // Where the logo sits. The name makes it smaller and moves it left
    let wordWidth = Mark.wordRight - Mark.left
    let big = min(size.width * 0.55, size.height * 0.46, 300) / (Mark.right - Mark.left)
    let small = min(size.width * 0.78, size.height * 0.9, 480) / wordWidth
    let gathered = first ? (still ? 1 : smooth((t - Mark.gather) / 0.62)) : 0
    let named = gathered * (1 - smooth(away / 0.42))
    let spring = Mark.crown + Mark.turn  // where the last arch turns into its legs
    var scale = big + (small - big) * named
    var focus = CGPoint(x: 512 + (Mark.left + wordWidth / 2 - 512) * named, y: 512)
    if leave != nil {
      // Towards the last arch, then through it
      focus.x += (lastArch - focus.x) * smooth(away / 0.5)
      focus.y += (spring - focus.y) * smooth(opened * 1.6)
      let doorway = Mark.turn - Mark.pitch - Mark.line / 2
      scale *= exp(log(hypot(size.width, size.height) / 2 / doorway * 1.12 / scale) * opened)
    }
    let place = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
      .scaledBy(x: scale, y: scale).translatedBy(x: -focus.x, y: -focus.y)

    // Colour, with the doorway cut out of it
    let fall = 1700 * pow(clamp((away - 0.2) / 0.38), 2.4)
    // Once only the last arch is left, its near legs catch up with the far ones
    let bowl = Mark.foot - Mark.turn
    let near = bowl + (Mark.foot + fall - bowl) * smooth((away - Mark.runOut) / 0.14)
    let door = smooth((away - 0.42) / 0.13)
    canvas.drawLayer { layer in
      field(in: &layer, size: size, time: still ? 1 : t)
      if door > 0 {
        layer.blendMode = .destinationOut
        layer.fill(
          arch(
            radius: (Mark.turn - Mark.pitch) * door, spring: spring, near: near, far: near
          ).applying(place), with: .color(.black))
      }
    }

    // The groove
    let span = Mark.right + (Mark.wordRight - Mark.right) * gathered * (1 - smooth(away / 0.3))
    let ink = GraphicsContext.Shading.linearGradient(
      Gradient(colors: (dark ? Mark.glow : Mark.plain).map(colour)),
      startPoint: CGPoint(x: Mark.left, y: Mark.top).applying(place),
      endPoint: CGPoint(x: span, y: Mark.base).applying(place))
    let style = StrokeStyle(lineWidth: Mark.line * scale, lineCap: .round, lineJoin: .round)
    let gone = smooth(away / Mark.runOut)
    let sway = still ? [0, 0, 0, 0, 0] : (0..<5).map { lift($0, t) * (1 - gone) }
    for (index, shift) in shifts.enumerated() {
      let reach = still ? 1 : smooth(
        (t - Mark.begin - Double(index) * 0.06) / (Mark.drawn - Mark.begin + 0.1))
      if gone < 1 {
        let (path, tail) = groove(shift, sway: sway, fall: fall)
        guard reach > 0.001 else { continue }
        canvas.stroke(
          path.trimmedPath(from: tail * gone, to: reach).applying(place), with: ink, style: style)
      } else {
        canvas.stroke(
          arch(radius: Mark.turn + shift, spring: spring, near: near, far: Mark.foot + fall)
            .applying(place), with: ink, style: style)
      }
    }
    if first {
      word(on: canvas, time: t, still: still, away: leave ?? 0, place: place, ink: ink, style: style)
    }
  }

  // MARK: Parts

  /// One line of the m, and how much of it lies before the last arch
  private func groove(_ shift: Double, sway: [Double], fall: Double) -> (Path, Double) {
    let turn = Mark.turn
    let x = 512 - 3 * turn
    let firstCrown = Mark.crown + turn + sway[1]
    let lastCrown = Mark.crown + turn + sway[3]
    let bowl = Mark.foot - turn + sway[2]
    let near = Mark.foot + sway[0]
    let far = Mark.foot + sway[4] + fall
    let wide = turn + shift
    let tight = turn - shift
    var path = Path()
    path.move(to: CGPoint(x: x - shift, y: near))
    path.addLine(to: CGPoint(x: x - shift, y: firstCrown))
    over(&path, x: x + turn, y: firstCrown, radius: wide)
    path.addLine(to: CGPoint(x: x + 2 * turn + shift, y: bowl))
    path.addArc(
      center: CGPoint(x: x + 3 * turn, y: bowl), radius: tight, startAngle: .degrees(180),
      endAngle: .degrees(0), clockwise: true)
    path.addLine(to: CGPoint(x: x + 4 * turn - shift, y: lastCrown))
    over(&path, x: x + 5 * turn, y: lastCrown, radius: wide)
    path.addLine(to: CGPoint(x: x + 6 * turn + shift, y: far))
    let before = near - firstCrown + .pi * wide + bowl - firstCrown + .pi * tight
    let after = bowl - lastCrown + .pi * wide + far - lastCrown
    return (path, before / (before + after))
  }

  /// The last arch on its own
  private func arch(radius: Double, spring: Double, near: Double, far: Double) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: lastArch - radius, y: near))
    path.addLine(to: CGPoint(x: lastArch - radius, y: spring))
    over(&path, x: lastArch, y: spring, radius: radius)
    path.addLine(to: CGPoint(x: lastArch + radius, y: far))
    return path
  }

  private func over(_ path: inout Path, x: Double, y: Double, radius: Double) {
    path.addArc(
      center: CGPoint(x: x, y: y), radius: radius, startAngle: .degrees(180),
      endAngle: .degrees(360), clockwise: false)
  }

  /// Moves the five ends and turns of the groove, from the left, like one string
  private func lift(_ part: Int, _ t: Double) -> Double {
    let turns = part == 0 || part == 4 ? 1 : 0.65
    let order = Double(part)
    let since = t - Mark.drawn - order * 0.07
    // Settles after it is drawn
    var y = since > 0 ? -sin(min(since * 6.2, 2 * .pi)) * exp(-2.6 * since) * 58 : 0
    // Keeps swaying while the app loads
    let waited = t - rest
    if waited > 0 {
      y -= 26 * smooth(waited / 0.6) * (1 - cos(waited * 6.6 - order * 0.6))
    }
    return y * turns
  }

  private func word(
    on canvas: GraphicsContext, time t: Double, still: Bool, away: Double,
    place: CGAffineTransform, ink: GraphicsContext.Shading, style: StrokeStyle
  ) {
    for (index, letter) in Mark.letters.enumerated() {
      for (order, stroke) in letter.enumerated() {
        let start = Mark.write + Double(index) * Mark.letterStep + Double(order) * Mark.strokeStep
        let reach = still ? 1 : smooth((t - start) / Mark.letterTime)
        // Leaving plays it backwards, from the last letter
        let kept = 1 - smooth((away - Double(4 - index) * 0.02) / 0.2)
        guard reach * kept > 0.001 else { continue }
        var path = Path()
        path.move(to: CGPoint(x: stroke[0][0], y: stroke[0][1]))
        for part in stroke.dropFirst() {
          if part.count == 6 {
            path.addCurve(
              to: CGPoint(x: part[4], y: part[5]), control1: CGPoint(x: part[0], y: part[1]),
              control2: CGPoint(x: part[2], y: part[3]))
          } else {
            path.addLine(to: CGPoint(x: part[0], y: part[1]))
          }
        }
        canvas.stroke(
          path.trimmedPath(from: 0, to: reach * kept).applying(place), with: ink, style: style)
      }
    }
  }

  /// Starts as the flat colour of the system launch screen and wakes up into the icon's field
  private func field(in layer: inout GraphicsContext, size: CGSize, time t: Double) {
    let tones = (dark ? Mark.night : Mark.bright).map(colour)
    let area = Path(CGRect(origin: .zero, size: size))
    layer.fill(area, with: .color(tones[1]))
    let reach = max(size.width, size.height)
    let drift = t * 0.8
    var glow = layer
    glow.opacity = smooth(t / 0.8)
    func light(_ tone: Color, x: Double, y: Double, reach: Double) {
      glow.fill(
        area,
        with: .radialGradient(
          Gradient(colors: [tone, tone.opacity(0)]),
          center: CGPoint(x: size.width * x, y: size.height * y), startRadius: 0, endRadius: reach))
    }
    light(tones[0], x: 0.08 + 0.1 * sin(drift), y: 0.02 + 0.05 * cos(drift), reach: reach * 0.72)
    light(
      tones[2], x: 0.95 - 0.12 * sin(drift * 0.8), y: 1 - 0.05 * cos(drift), reach: reach * 0.82)
  }

  // MARK: Motion

  private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
  /// Starts and stops without a visible edge
  private func smooth(_ x: Double) -> Double {
    let v = clamp(x)
    return v * v * v * (v * (6 * v - 15) + 10)
  }
  private func colour(_ hex: UInt32) -> Color {
    Color(
      .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
      blue: Double(hex & 255) / 255)
  }
}
