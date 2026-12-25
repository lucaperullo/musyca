import SwiftUI

private struct SungWord: TextAttribute {
  let index: Int
}

struct LyricLine: View {
  let words: [Word]
  let active: Bool
  let paused: Bool
  let clock: () -> Double
  @AppStorage(LyricSize.setting) private var size = LyricSize.medium
  @Environment(\.lyricScale) private var scale

  private var lyric: Text {
    guard let first = words.first else { return Text("") }
    let initial = Text(verbatim: first.text).customAttribute(SungWord(index: 0))
    return words.enumerated().dropFirst().reduce(initial) { text, entry in
      let part = Text(verbatim: entry.element.text).customAttribute(SungWord(index: entry.offset))
      return Text("\(text) \(part)")
    }
  }

  var body: some View {
    let line = lyric
    Group {
      if active {
        FrameContent(paused: paused) {
          #if DEVICE_METRICS
            let _ = MotionCheck.shared.view("lyric")
          #endif
          let position = clock()
          let singing =
            position >= (words.first?.start ?? 0) && position <= (words.last?.end ?? 0) + 0.4
          line.textRenderer(SungLetters(words: words, time: singing ? position : nil))
            #if DEBUG
              .onChange(
                of: words.last(where: { $0.start <= position && position < $0.end })?.start,
                initial: true
              ) { _, value in
                if let value { PlaybackCheck.cue(value, position: position) }
              }
            #endif
        }
      } else {
        line.opacity(0.36)
      }
    }
    .font(.system(size: size.points * scale, weight: .bold, design: .rounded))
    .foregroundStyle(.white)
    .multilineTextAlignment(.leading)
    .lineSpacing(3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityLabel(words.map(\.text).joined(separator: " "))
  }
}

private struct SungLetters: TextRenderer {
  let words: [Word]
  let time: Double?

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    var counts = [Int](repeating: 0, count: words.count)
    var offsets = counts
    for line in layout {
      for run in line {
        if let key = run[SungWord.self], counts.indices.contains(key.index) {
          counts[key.index] += run.count
        }
      }
    }
    for line in layout {
      for run in line {
        guard let key = run[SungWord.self], words.indices.contains(key.index) else { continue }
        let word = words[key.index]
        let start = offsets[key.index]
        offsets[key.index] += run.count
        guard let time, time > word.start else {
          var dim = context
          dim.opacity = time == nil ? 0.36 : 0.50
          dim.draw(run)
          continue
        }
        guard time < word.end, word.end > word.start else {
          context.draw(run)
          continue
        }
        let progress = (time - word.start) / (word.end - word.start)
        let sweep = progress * Double(counts[key.index]) - Double(start)
        let rtl = run.layoutDirection == .rightToLeft
        for (i, glyph) in run.enumerated() {
          let ordinal = rtl ? run.count - 1 - i : i
          let fraction = sweep - Double(ordinal)
          if fraction >= 1 {
            context.draw(glyph)
          } else {
            var dim = context
            dim.opacity = 0.50
            dim.draw(glyph)
            if fraction > 0 {
              var lit = context
              var rect = glyph.typographicBounds.rect
              let width = rect.width * fraction
              if rtl { rect.origin.x = rect.maxX - width }
              rect.size.width = width
              lit.clip(to: Path(rect.insetBy(dx: 0, dy: -3)))
              lit.draw(glyph)
            }
          }
        }
      }
    }
  }
}
