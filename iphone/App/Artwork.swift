import SwiftUI
import UIKit

actor ArtworkStore {
  static let shared = ArtworkStore()
  private var running: [String: Task<UIImage?, Never>] = [:]
  private let memory = NSCache<NSString, UIImage>()

  init() {
    memory.totalCostLimit = 56 * 1024 * 1024
    memory.countLimit = 120
  }

  func load(_ track: Track, large: Bool = true) async -> UIImage? {
    if let full = memory.object(forKey: track.id as NSString) { return full }
    let key = track.id + (large || track.video == nil ? "" : ".small")
    if let image = memory.object(forKey: key as NSString) { return image }
    if let task = running[key] { return await task.value }
    let task = Task<UIImage?, Never> {
      guard let decoded = await track.decodeImage(large: large) else { return nil }
      if max(decoded.size.width, decoded.size.height) > 900 {
        return await decoded.byPreparingThumbnail(ofSize: CGSize(width: 900, height: 900))
      }
      return await decoded.byPreparingForDisplay() ?? decoded
    }
    running[key] = task
    let image = await task.value
    if let image {
      let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 262144
      memory.setObject(image, forKey: key as NSString, cost: cost)
    }
    running[key] = nil
    return image
  }

  func palette(_ song: Track) async -> SleevePalette {
    guard let cg = await load(song)?.cgImage else { return .fallback(song) }
    let count = 12
    var buffer = [UInt8](repeating: 0, count: count * count * 4)
    buffer.withUnsafeMutableBytes { raw in
      guard
        let ctx = CGContext(
          data: raw.baseAddress, width: count, height: count, bitsPerComponent: 8,
          bytesPerRow: count * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return }
      ctx.interpolationQuality = .medium
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: count, height: count))
    }
    var samples = [(h: Double, s: Double, b: Double, weight: Double)]()
    for i in stride(from: 0, to: buffer.count, by: 4) {
      let c = UIColor(
        red: CGFloat(buffer[i]) / 255, green: CGFloat(buffer[i + 1]) / 255,
        blue: CGFloat(buffer[i + 2]) / 255, alpha: 1)
      var h: CGFloat = 0
      var s: CGFloat = 0
      var b: CGFloat = 0
      var a: CGFloat = 0
      c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
      if b > 0.1 { samples.append((h, s, b, (s + 0.12) * b)) }
    }
    guard !samples.isEmpty else { return .fallback(song) }
    let chromatic = samples.filter { $0.s > 0.18 }
    if chromatic.count < 5 {
      return SleevePalette(
        top: Color(white: 0.43), side: Color(white: 0.30), bottom: Color(white: 0.08))
    }
    let bins = Dictionary(grouping: chromatic) { Int(($0.h * 16).rounded()) % 16 }
    let weights = bins.mapValues { $0.reduce(0.0) { $0 + $1.weight } }
    guard let dominant = weights.max(by: { $0.value < $1.value }),
      let first = bins[dominant.key]?.max(by: { $0.weight < $1.weight })
    else { return .fallback(song) }
    let contrast = weights.filter {
      let delta = abs($0.key - dominant.key)
      return min(delta, 16 - delta) > 1 && $0.value > dominant.value * 0.18
    }.max(by: { $0.value < $1.value })
    let second =
      contrast.map { Double($0.key) / 16.0 } ?? (first.h + 0.94).truncatingRemainder(dividingBy: 1)
    return SleevePalette(
      top: Color(hue: first.h, saturation: min(0.82, first.s * 0.78 + 0.15), brightness: 0.68),
      side: Color(hue: second, saturation: 0.66, brightness: 0.50),
      bottom: Color(hue: first.h, saturation: 0.49, brightness: 0.15))
  }
}

struct SleevePalette {
  let top: Color
  let side: Color
  let bottom: Color

  static func fallback(_ track: Track) -> Self {
    let pairs: [(Double, Double)] = [
      (0.96, 0.07), (0.52, 0.66), (0.72, 0.92), (0.08, 0.94), (0.48, 0.55), (0.60, 0.72),
    ]
    let pair = pairs[track.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % pairs.count }]
    return Self(
      top: Color(hue: pair.0, saturation: 0.76, brightness: 0.99),
      side: Color(hue: pair.1, saturation: 0.73, brightness: 0.89),
      bottom: Color(hue: pair.0, saturation: 0.55, brightness: 0.18))
  }
}

struct MissingSleeve: View {
  let palette: SleevePalette
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let center = CGPoint(x: w * 0.69, y: size.height * 0.5)
      let rect = CGRect(origin: .zero, size: size)
      context.fill(
        Path(rect),
        with: .linearGradient(
          Gradient(colors: [palette.top, palette.side, palette.bottom]), startPoint: .zero,
          endPoint: CGPoint(x: w, y: w * 1.35)))
      let radius = w * 0.435
      let disc = CGRect(
        x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
      context.fill(
        Path(ellipseIn: disc),
        with: .conicGradient(
          Gradient(colors: [
            .black.opacity(0.84), .black.opacity(0.4), .black.opacity(0.85), .black.opacity(0.53),
            .black.opacity(0.84),
          ]), center: center, angle: .degrees(-35)))
      for i in 0..<(w > 100 ? 21 : 7) {
        let inset = w * 0.009 + CGFloat(i) * w * (w > 100 ? 0.012 : 0.034)
        context.stroke(
          Path(ellipseIn: disc.insetBy(dx: inset, dy: inset)), with: .color(.white.opacity(0.13)),
          lineWidth: max(0.36, w * 0.0016))
      }
      context.fill(
        Path(ellipseIn: disc.insetBy(dx: w * 0.29, dy: w * 0.29)), with: .color(palette.side))
      context.fill(
        Path(ellipseIn: disc.insetBy(dx: w * 0.41, dy: w * 0.41)),
        with: .color(.black.opacity(0.78)))
      context.fill(
        Path(CGRect(x: 0, y: 0, width: w * 0.41, height: w)),
        with: .linearGradient(
          Gradient(colors: [palette.side, palette.top]), startPoint: .zero,
          endPoint: CGPoint(x: 0, y: w)))
      for i in 0..<7 {
        let h = CGFloat([2, 4, 7, 5, 9, 6, 3][i]) * w * 0.029
        context.fill(
          Path(
            roundedRect: CGRect(
              x: w * (0.047 + Double(i) * 0.046), y: (w - h) / 2, width: w * 0.026, height: h),
            cornerRadius: w * 0.02), with: .color(.white.opacity(0.9)))
      }
    }.aspectRatio(1, contentMode: .fit)
  }
}

struct Cover: View {
  let track: Track
  var radius: CGFloat = 10
  var large = false
  @State private var displayed: UIImage?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Color.clear.aspectRatio(1, contentMode: .fit)
      .overlay {
        if let displayed {
          Image(uiImage: displayed).resizable().scaledToFill().transition(.opacity)
        } else {
          MissingSleeve(palette: .fallback(track))
        }
      }
      .clipShape(.rect(cornerRadius: radius, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(
          .primary.opacity(0.08), lineWidth: 0.6)
      }
      .task(id: track.id + String(track.saved)) {
        if large, displayed == nil, track.video != nil {
          let preview = await ArtworkStore.shared.load(track, large: false)
          if !Task.isCancelled { displayed = preview }
        }
        let next = await ArtworkStore.shared.load(track, large: large)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: reduceMotion ? 0.06 : 0.19)) { displayed = next }
      }
      .accessibilityHidden(true)
  }
}

extension View {
  /// The colours of a song's picture behind a page
  func pageWash(_ track: Track?) -> some View {
    #if targetEnvironment(macCatalyst)
    modifier(MacPageWash(track: track))
    #else
    background { AlbumWash(track: track) }
    #endif
  }
}

struct AlbumWash: View {
  let track: Track?
  var immersive = false
  /// Instead of what Settings says
  var colourful: Bool?
  @Environment(\.colorScheme) var scheme
  @State private var palette: SleevePalette?
  @AppStorage("coverColours") private var colours = true
  var body: some View {
    let colours = colourful ?? self.colours
    let shown = colours ? palette : nil
    let top = shown?.top ?? (colours ? Color.pink : Color(white: 0.36))
    let edge = shown?.side ?? (colours ? Color.indigo : Color(white: 0.24))
    let bottom = shown?.bottom ?? (colours ? Color.black : Color(white: 0.07))
    let background = scheme == .dark ? Color(white: 0.045) : Color(uiColor: .systemBackground)
    ZStack {
      if immersive {
        LinearGradient(
          colors: [top, edge, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        RadialGradient(
          colors: [top.opacity(0.65), .clear], center: .trailing, startRadius: 0, endRadius: 330)
        LinearGradient(
          colors: [.black.opacity(0.08), .black.opacity(0.28), .black.opacity(0.64)],
          startPoint: .top, endPoint: .bottom)
      } else {
        background
        LinearGradient(
          colors: [top.opacity(scheme == .dark ? 0.37 : 0.16), .clear], startPoint: .top,
          endPoint: UnitPoint(x: 0.5, y: 0.46))
        RadialGradient(
          colors: [edge.opacity(scheme == .dark ? 0.21 : 0.12), .clear], center: .topTrailing,
          startRadius: 0, endRadius: 320)
      }
    }
    .ignoresSafeArea()
    .task(id: track?.id) {
      guard let track else {
        palette = nil
        return
      }
      let next = await ArtworkStore.shared.palette(track)
      guard !Task.isCancelled else { return }
      withAnimation(.easeInOut(duration: 0.28)) { palette = next }
    }
  }
}
