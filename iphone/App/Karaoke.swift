import SwiftUI
import UniformTypeIdentifiers

enum Timing {
  static func parse(_ body: String, duration: Double) -> [Word] {
    let regex = try! NSRegularExpression(pattern: #"[\[<](\d+):(\d+(?:\.\d+)?)[\]>]"#)
    var rows: [(start: Double, text: String, line: Int, enhanced: Bool)] = []
    var offset = 0.0
    for (lineIndex, line) in body.components(separatedBy: .newlines).enumerated() {
      if line.lowercased().hasPrefix("[offset:"), let ms = Double(line.dropFirst(8).dropLast()) {
        offset = ms / 1000
        continue
      }
      let text = line as NSString
      let times = regex.matches(in: line, range: NSRange(location: 0, length: text.length))
      let wordTags = line.contains("<")
      for (i, t) in times.enumerated() {
        let start =
          (Double(text.substring(with: t.range(at: 1))) ?? 0) * 60
          + (Double(text.substring(with: t.range(at: 2))) ?? 0)
        let end = i + 1 < times.count ? times[i + 1].range.location : text.length
        let part = text.substring(
          with: NSRange(location: NSMaxRange(t.range), length: end - NSMaxRange(t.range))
        ).trimmingCharacters(in: .whitespaces)
        if part.isEmpty && i + 1 < times.count && wordTags { continue }
        let content =
          !wordTags && part.isEmpty && times.count > 1
          ? text.substring(from: NSMaxRange(times.last!.range)).trimmingCharacters(in: .whitespaces)
          : part
        rows.append((start, content, lineIndex, wordTags))
      }
    }
    rows.sort { $0.start < $1.start }
    var result: [Word] = []
    for (i, row) in rows.enumerated() {
      let words = row.text.split(whereSeparator: \.isWhitespace)
      guard !words.isEmpty else { continue }
      let next = i + 1 < rows.count ? rows[i + 1].start : max(duration, row.start + 1)
      guard next > row.start else { continue }
      // Preserve marked words and rests. Only estimate the inside of a line without word tags.
      if row.enhanced && words.count == 1 {
        result.append(
          Word(
            start: max(0, row.start - offset), end: max(0, next - offset), text: row.text,
            lineNumber: row.line))
        continue
      }
      let weights = words.map { word in
        let letters = Double(word.filter { $0.isLetter || $0.isNumber }.count)
        return sqrt(max(1, letters))
      }
      let weight = weights.reduce(0, +)
      let span = min(next - row.start, max(1.35, weight * 0.78))
      var cursor = row.start - offset
      for (part, length) in zip(words, weights) {
        let finish = cursor + span * length / weight
        if finish > 0 {
          result.append(
            Word(start: max(0, cursor), end: finish, text: String(part), lineNumber: row.line))
        }
        cursor = finish
      }
    }
    return result
  }

  static func lines(_ words: [Word], stable: Bool = false) -> [[Word]] {
    var lines: [[Word]] = []
    var line: [Word] = []
    for w in words {
      if let last = line.last,
        w.lineNumber != last.lineNumber || line.count >= 9 || (!stable && w.start - last.end > 0.6)
          || (!stable && line.count >= 3 && ".!?,;".contains(last.text.last ?? " "))
      {
        lines.append(line)
        line = []
      }
      line.append(w)
    }
    if !line.isEmpty { lines.append(line) }
    return lines
  }
}

struct SingAlong: View {
  let lines: [[Word]]
  let active: Bool
  let paused: Bool
  let clock: () -> Double
  let seek: (Double) -> Void
  let loop: (([Word]) -> Void)?
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var selected = 0

  private func index(at position: Double) -> Int {
    var lo = 0
    var hi = lines.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if (lines[mid].first?.start ?? 0) <= position { lo = mid + 1 } else { hi = mid }
    }
    return max(0, lo - 1)
  }

  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 22) {
          ForEach(lines.indices, id: \.self) { i in
            let row = lines[i]
            Button {
              if let first = row.first { seek(first.start) }
            } label: {
              LyricLine(words: row, active: active && selected == i, paused: paused, clock: clock)
            }.buttonStyle(.plain).id(i)
              .contextMenu {
                if let loop {
                  Button("Loop this line", systemImage: "repeat.1") { loop(row) }
                }
                Button("Jump to line", systemImage: "play.fill") {
                  if let first = row.first { seek(first.start) }
                }
              }
          }
        }.padding(.vertical, 42)
      }
      .responsiveScroll().scrollIndicators(.hidden)
      .mask(
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0), .init(color: .black, location: 0.09),
            .init(color: .black, location: 0.89), .init(color: .clear, location: 1),
          ], startPoint: .top, endPoint: .bottom)
      )
      .background {
        if active {
          FrameContent(paused: paused) {
            let position = clock()
            Color.clear.onChange(of: index(at: position), initial: true) { _, i in
              let jump = abs(i - selected) > 1
              guard i != selected || i > 0 else { return }
              selected = i
              withAnimation(reduced || jump ? nil : .smooth(duration: 0.30)) {
                reader.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.38))
              }
            }
          }
        }
      }
    }
  }
}

struct NowPlaying: View {
  @AppStorage(LyricSize.setting) private var lyricSize = LyricSize.medium
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  #if DEBUG
    @State private var karaoke = PlaybackCheck.enabled
  #else
    @State private var karaoke = false
  #endif
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var queueVisible = false
  @State private var timingVisible = false
  @State private var findingLine = false
  @GestureState private var swipe: CGFloat = 0
  private var smallCover: Bool { karaoke || queueVisible }
  private func compactTitle(_ wide: Bool) -> Bool { !wide && smallCover }
  private var movement: Animation {
    reduced ? .easeOut(duration: 0.13) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.26)
  }
  @State private var importLyrics = false
  @State private var problem: String?
  @State private var lines: [[Word]] = []
  @State private var shift = 0.0
  private func adjustmentKey(_ song: Track) -> String { library.lyricShiftKey(song) }
  private var lyricClock: Double { library.lyricClock }
  @ObservedObject private var singer = Singer.shared
  /// The lyrics make room for the singer's volume while it is open.
  private var singerRoom: CGFloat { library.singerCanBeTurnedDown && singer.on ? 58 : 0 }

  private func header(_ track: Track, wide: Bool = false) -> some View {
    HStack(spacing: 8) {

      VStack(alignment: .leading, spacing: 4) {
        Text(track.title)
          .font(compactTitle(wide) ? .headline : .system(.title2, design: .rounded, weight: .bold))
          .minimumScaleFactor(0.82)
        Text(library.byline(track)).font(compactTitle(wide) ? .subheadline : .title3)
          .foregroundStyle(.white.opacity(0.7))
      }.lineLimit(1).id(track.id).transition(.opacity)
        .layoutPriority(1)
      Spacer(minLength: 0)
      FavouriteButton(track, library: library)
      DislikeButton(library: library, song: track)
      Menu {
        if player.practiceLine != nil {
          Button("Stop looping", systemImage: "repeat.1") { player.practice(nil) }
        }
        if !lines.isEmpty {
          Button("Find a line", systemImage: "text.magnifyingglass") { findingLine = true }
        }
        if library.online {
          ServerSave(room: library.speakers, library: library, song: track)
          Button("Add to home queue", systemImage: "hifispeaker.2") {
            library.addToRoom([track])
          }
        }
        Button("Add to Playlist", systemImage: "text.badge.plus") {
          library.playlists.sheet = .choose(track)
        }
        Button("Import timed lyrics (.lrc)", systemImage: "text.document") {
          importLyrics = true
        }
        if let video = track.video {
          ShareLink(item: video.musicURL) {
            Label("Share Song", systemImage: "square.and.arrow.up")
          }
        } else if !track.saved {
          Button("Save on \(Output.phone.rawValue)", systemImage: "arrow.down.circle") {
            Task { await library.save(track) }
          }
        }
      } label: {
        Image(systemName: "ellipsis").font(.body.weight(.bold)).frame(width: 38, height: 38)
          .background(.white.opacity(0.13), in: .circle).frame(width: 44, height: 44)
      }.buttonStyle(.plain).accessibilityLabel("Song options")
    }.frame(minHeight: 56)
  }
  private func seekLyric(_ value: Double) {
    player.practice(nil)
    Task { await library.seek(max(0, value - shift)) }
  }
  private func loopLine(_ line: [Word]) {
    guard let first = line.first, let last = line.last else { return }
    let start = max(0, first.start - shift - 0.18)
    let end = min(library.duration, last.end - shift + 0.28)
    if end > start + 0.3 { player.practice(start..<end) }
  }
  private func loopCurrent() {
    if player.practiceLine != nil {
      player.practice(nil)
      return
    }
    let time = lyricClock + shift
    if let row = lines.last(where: { ($0.first?.start ?? 0) <= time }) ?? lines.first {
      loopLine(row)
    }
  }

  @ViewBuilder private func lyricsPanel(_ track: Track) -> some View {
    Group {
      if let text = library.untimed {
        if text == "Instrumental" {
          ContentUnavailableView("Instrumental", systemImage: "waveform")
        } else {
          ScrollView {
            Text(text).font(.system(size: lyricSize.points * 0.8, weight: .bold, design: .rounded))
              .lineSpacing(8).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,24)
          }
          Label("Offline lyrics · No timing available",systemImage:"text.alignleft").font(.footnote)
        }
      } else if !lines.isEmpty {
        SingAlong(
          lines: lines, active: expanded && karaoke,
          paused: !library.playing || library.buffering,
          clock: {
            max(
              0, lyricClock + shift)
          },
          seek: seekLyric, loop: library.remoteTrack == nil ? loopLine : nil)
          .padding(.trailing, singerRoom)
          .overlay(alignment: .bottomTrailing) {
            if library.singerCanBeTurnedDown { SingerControl().padding(.bottom, 14) }
          }
        HStack(spacing: 4) {
          outputButton("magnifyingglass", selected: findingLine) { findingLine = true }
            .accessibilityLabel("Find a line")
          Spacer(minLength: 0)
          if library.remoteTrack != nil {
            Label(library.usingSharedCues ? "Shared timing" : "Offline lyrics", systemImage: "waveform")
              .font(.caption.weight(.medium))
          } else if track.video != nil {
            let activeWords =
              lines.last { ($0.first?.start ?? 0) <= lyricClock + shift }
              ?? lines.first ?? []
            let mode =
              activeWords.contains(where: { $0.matched == true })
              ? "Voice matched" : (library.matching ? "Auto timing" : "Estimated")
            Button {
              timingVisible = true
            } label: {
              HStack(spacing: 7) {
                Image(systemName: "slider.horizontal.3")
                Text(mode)
                if abs(shift) > 0.01 { Text("\(shift,specifier:"%+.1f") s").monospacedDigit() }
              }.font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 13).padding(.vertical, 8).background(
                  .white.opacity(0.10), in: .capsule)
            }.buttonStyle(TouchFeedback()).accessibilityHint("Adjust lyric timing")
              .popover(isPresented: $timingVisible) {
                VStack(alignment: .leading, spacing: 15) {
                  Text("Lyric timing").font(.headline)
                  Stepper("\(shift,specifier:"%+.1f") s", value: $shift, in: -30...30, step: 0.1)
                    .monospacedDigit().onChange(of: shift) { _, v in
                      UserDefaults.standard.set(v, forKey: adjustmentKey(track))
                    }
                  Button("Reset timing") {
                    shift = 0
                    UserDefaults.standard.set(0, forKey: adjustmentKey(track))
                  }
                  .foregroundStyle(.pink)
                }.padding(20).frame(minWidth: 250).presentationCompactAdaptation(.popover)
              }
          }
          Spacer(minLength: 0)
          outputButton("arrow.up.left.and.arrow.down.right", selected: false) { Stage.shared.show() }
            .accessibilityLabel("Karaoke on the whole screen")
          if library.remoteTrack == nil {
            outputButton("repeat.1", selected: player.practiceLine != nil) { loopCurrent() }
              .accessibilityLabel(player.practiceLine == nil ? "Loop line" : "Stop looping")
          }
        }
      } else if library.fetchingLyrics {
        ProgressView("Finding lyrics…").frame(maxHeight: .infinity)
      } else {
        ContentUnavailableView {
          Label("Karaoke", systemImage: "music.mic")
        } description: {
          Text(
            library.remoteTrack != nil || track.video != nil
              ? (library.lyricFailure ?? "No synced lyrics available.")
              : library.words == nil
                ? "No timed lyrics found for this song."
                : "No words detected in this recording.")
        } actions: {
          if !track.episode { Button("Import LRC file") { importLyrics = true }.buttonStyle(.bordered) }
        }
      }
    }

  }
  private func outputButton(_ icon: String, selected: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 20, weight: .medium))
        .frame(width: 48, height: 44)
        .foregroundStyle(.white.opacity(selected ? 1 : 0.76))
        .background(
          .white.opacity(selected ? 0.2 : 0), in: .rect(cornerRadius: 14, style: .continuous))
    }.buttonStyle(TouchFeedback(scale: 0.94))
  }

  /// The home and this device, for everyone who has a home.
  @ViewBuilder private var homeChoices: some View {
    if library.nearby.paired {
      ForEach(Output.allCases, id: \.self) { route in
        Button(route.label) { Task { await library.select(route) } }
      }
      Divider()
    }
  }

  @ViewBuilder private var tvChoices: some View {
    if let tv = player.television {
      SwiftUI.Section(tv.name) {
        Button("Disconnect", systemImage: "xmark.circle") { player.leaveTV() }
      }
    } else {
      Button("Play on a TV…", systemImage: "tv") { library.choosingTV = true }
    }
  }

  private func outputs(_ track: Track) -> some View {
    HStack {
      outputButton(
        karaoke ? "quote.bubble.fill" : "quote.bubble",
        selected: karaoke || player.practiceLine != nil
      ) {
        queueVisible = false
        karaoke.toggle()
      }.accessibilityLabel("Karaoke").accessibilityValue(karaoke ? "On" : "Off")
      Spacer()
      if track.video != nil && library.remoteTrack == nil {
        HStack(spacing: 2) {
          if player.television == nil { AirPlay().frame(width: 58, height: 44).accessibilityLabel("AirPlay") }
          Menu {
            homeChoices
            tvChoices
          } label: {
            if let tv = player.television {
              Label(tv.name, systemImage: "tv.fill").font(.subheadline.weight(.medium)).lineLimit(1)
                .foregroundStyle(.white).frame(minHeight: 44)
            } else if library.nearby.paired {
              Label(Output.phone.rawValue, systemImage: Output.deviceIcon).font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.84)).frame(minHeight: 44)
            } else {
              Image(systemName: "tv").font(.system(size: 19, weight: .medium)).frame(width: 48, height: 44)
                .foregroundStyle(.white.opacity(0.76)).contentShape(.rect)
            }
          }.accessibilityLabel(library.nearby.paired ? "Plays on" : "Play on a TV")
        }
      } else {
        if library.remoteTrack != nil { PlayHereButton(library: library) }
        Menu {
          ForEach(Output.allCases, id: \.self) { route in
            Button(route.label) { Task { await library.select(route) } }
          }
          Divider()
          tvChoices
        } label: {
          Label(
            library.remoteTrack != nil ? Output.house : Output.phone.rawValue,
            systemImage: library.remoteTrack != nil ? "hifispeaker.2.fill" : Output.deviceIcon
          )
          .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(.white.opacity(0.84)).frame(
            minHeight: 44)
        }
      }
      Spacer()
      outputButton("list.bullet", selected: queueVisible) {
        karaoke = false
        queueVisible.toggle()
      }.accessibilityLabel("Queue").accessibilityValue(queueVisible ? "Open" : "Closed")
    }
  }

  #if targetEnvironment(macCatalyst)
  private func desktopPlayer(_ track: Track, size: CGSize) -> some View {
    let width = min(1170, size.width - 64)
    let column = min(505, width * 0.46)
    let edge = min(column, max(120, size.height - (library.remoteTrack == nil ? 324 : 365) - (player.streamError == nil ? 0 : 36)))
    return VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button { expanded = false } label: {
          Image(systemName: "chevron.down").font(.body.bold()).frame(width: 38, height: 38)
            .glassEffect(.regular.interactive(), in: .circle)
        }.buttonStyle(.plain).help("Minimise player  ⌘L").accessibilityLabel("Minimise player")
          .keyboardShortcut(.cancelAction)
        Text("Now Playing").font(.headline)
        Spacer()
        if library.remoteTrack != nil { PlayHereButton(library: library) }
        Menu {
          ForEach(Output.allCases, id: \.self) { route in
            Button(route.label) { Task { await library.select(route) } }
          }
          Divider()
          tvChoices
        } label: {
          Label(player.television?.name ?? (library.remoteTrack == nil ? "This Mac" : Output.house),
                systemImage: player.television != nil ? "tv.fill" : library.remoteTrack == nil ? Output.deviceIcon : "hifispeaker.2.fill")
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 15).frame(height: 37)
            .glassEffect(.regular.interactive(), in: .capsule)
        }.buttonStyle(.plain).menuIndicator(.hidden)
      }.frame(height: 70)
      HStack(spacing: max(32, width * 0.055)) {
        VStack(spacing: 6) {
          Spacer(minLength: 0)
          Cover(track: track, radius: 21, large: true)
            .frame(width: edge, height: edge)
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
          Spacer(minLength: 4)
          header(track, wide: true)
          if let failure = player.streamError, track.video != nil {
            Text(failure).font(.footnote).lineLimit(2)
          }
          PlaybackRail(library: library, playing: expanded && library.playing,
                       buffering: library.buffering).id(track.id)
          Transport(library: library, player: player)
          if library.remoteTrack != nil { PlaybackVolume(library: library) }
          Spacer(minLength: 3)
        }.frame(width: column)
        VStack(spacing: 10) {
          HStack(spacing: 4) {
            ForEach([false, true], id: \.self) { lyric in
              Button {
                withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { karaoke = lyric }
              } label: {
                Label(lyric ? "Lyrics" : "Queue", systemImage: lyric ? "quote.bubble" : "list.bullet")
                  .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 36)
                  .background(.white.opacity(karaoke == lyric ? 0.2 : 0), in: Capsule())
                  .contentShape(.capsule)
              }.buttonStyle(TouchFeedback()).accessibilityAddTraits(karaoke == lyric ? .isSelected : [])
            }
          }.padding(4).glassEffect(.regular, in: .capsule).frame(maxWidth: 310)
          if karaoke { lyricsPanel(track) }
          else { QueuePane(library: library, player: player, visible: expanded) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .padding(20).background(.black.opacity(0.13), in: .rect(cornerRadius: 28))
          .overlay { RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.1), lineWidth: 0.7) }
      }.padding(.bottom, 25)
    }.frame(width: width, height: size.height).frame(maxWidth: .infinity)
  }
  #endif

  private func playerContent(_ track: Track, size: CGSize) -> some View {
    let short = size.height < 705
    let inset: CGFloat = short ? 22 : 29
    let edge = min(
      size.width - 2 * inset,
      max(120, size.height - (short ? 345 : 396) - (player.streamError == nil ? 0 : 44)))
    let compact = smallCover
    let controlsHeight: CGFloat = short ? 176 : 202
    let errorHeight: CGFloat = player.streamError == nil ? 0 : 44
    let showVolume = library.remoteTrack != nil || PhoneVolume.available
    let volumeHeight: CGFloat = showVolume ? 46 : 0
    let controlsExtra: CGFloat = volumeHeight
    let bodyHeight = max(120, size.height - 34 - controlsHeight - controlsExtra - errorHeight - 6)
    let extra = max(0, bodyHeight - edge - 56)
    let artworkTop = extra * 0.25
    let titlesTop = compact ? 0 : artworkTop + edge + extra * 0.5
    let showsLyrics = expanded && karaoke
    let showsQueue = expanded && queueVisible
    return VStack(spacing: 0) {
      Button {
        expanded = false
      } label: {
        Capsule().fill(.white.opacity(0.44)).frame(width: 42, height: 5)
          .frame(maxWidth: .infinity, minHeight: 34).contentShape(.rect)
      }.accessibilityLabel("Minimise player").buttonStyle(TouchFeedback())
      ZStack(alignment: .topLeading) {
        Cover(track: track, radius: 16, large: true)
          .frame(width: edge, height: edge)
          .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
          .scaleEffect(compact ? 52 / edge : 1, anchor: .topLeading)
          .scaleEffect(!compact && !library.playing && !reduced ? 0.93 : 1)
          .offset(
            x: compact ? 0 : (size.width - 2 * inset - edge) / 2 + (reduced ? 0 : swipe * 0.20),
            y: compact ? 2 : artworkTop
          )
          .animation(reduced || swipe != 0 ? nil : .smooth(duration: 0.22), value: swipe)
          .gesture(
            DragGesture(minimumDistance: 16)
              .updating($swipe) { value, state, _ in
                if abs(value.translation.width) > abs(value.translation.height) * 1.5 {
                  state = value.translation.width
                }
              }.onEnded { v in
                let delta = v.translation
                guard abs(delta.width) > abs(delta.height) * 1.5,
                  abs(delta.width) > 65 || abs(v.predictedEndTranslation.width) > 135
                else { return }
                Task { await library.skip(delta.width < 0 ? 1 : -1) }
              }, including: library.playbackQueue.count > 1 && !compact ? .all : .none
          )
          .opacity(reduced && compact ? 0 : 1)
          .animation(reduced ? nil : movement, value: compact)
        header(track)
          .padding(.leading, compact && !reduced ? 62 : 0)
          .transaction { $0.animation = nil }
          .offset(y: titlesTop)
          .animation(reduced ? nil : movement, value: compact)
        VStack(spacing: 0) { lyricsPanel(track) }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.top, 58)
          .opacity(karaoke ? 1 : 0)
          .animation(.easeOut(duration: 0.16), value: karaoke)
          .allowsHitTesting(showsLyrics)
          .accessibilityHidden(!showsLyrics)
        QueuePane(library: library, player: player, visible: showsQueue)
          .padding(.top, 58)
          .transaction { $0.animation = nil }
          .opacity(queueVisible ? 1 : 0)
          .animation(.easeOut(duration: 0.16), value: queueVisible)
          .allowsHitTesting(showsQueue)
          .accessibilityHidden(!showsQueue)
      }
      .frame(
        maxWidth: .infinity, minHeight: bodyHeight, maxHeight: bodyHeight, alignment: .topLeading)
      if let failure = player.streamError, track.video != nil {
        Text(failure).font(.footnote.weight(.medium)).lineLimit(2).frame(
          maxWidth: .infinity, minHeight: 44, alignment: .leading)
      }
      VStack(spacing: 0) {
        PlaybackRail(
          library: library, playing: expanded && library.playing, buffering: library.buffering
        ).id(track.id)
        Spacer(minLength: 2)
        Transport(library: library, player: player)
        Spacer(minLength: 2)
        if showVolume {
          PlaybackVolume(library: library)
            .frame(height: controlsExtra)
        }
        outputs(track)
      }.frame(height: controlsHeight + controlsExtra)
    }.padding(.horizontal, inset).padding(.bottom, 6)
      .frame(width: size.width, height: size.height)
      .animation(.easeOut(duration: 0.18), value: track.id)
  }

  var body: some View {
    if let track = library.current {
      GeometryReader { geo in
        #if targetEnvironment(macCatalyst)
        if geo.size.width >= 800 {
          desktopPlayer(track, size: geo.size)
        } else {
          playerContent(track, size: geo.size)
        }
        #else
        playerContent(track, size: geo.size)
        #endif
      }.tint(.white).foregroundStyle(.white).environment(\.colorScheme, .dark)
        #if DEVICE_METRICS
          .onReceive(NotificationCenter.default.publisher(for: MotionCheck.panel)) { message in
            guard MotionCheck.enabled, let panel = message.object as? String else { return }
            queueVisible = panel == "queue"
            karaoke = panel == "lyrics"
          }
        #endif
        .onChange(of: karaoke) { _, _ in DisplayPacing.shared.animate() }
        .onChange(of: expanded && karaoke) { _, shown in Singer.shared.lyrics(shown: shown) }
        .onChange(of: queueVisible) { _, _ in DisplayPacing.shared.animate() }
        .onChange(of: library.words, initial: true) { _, value in
          lines = Timing.lines(value ?? [], stable: library.remoteTrack != nil)
        }
        .onChange(of: adjustmentKey(track), initial: true) { _, key in
          shift = library.remoteTrack == nil ? UserDefaults.standard.double(forKey: key) : 0
        }
        .task(id: track.id) {
          if library.remoteTrack == nil && track.video == nil && library.words == nil && library.online {
            await library.fetchLyrics(track)
          }
        }
        .onChange(of: library.problem) { _, value in
          if let value, karaoke {
            problem = value
            library.problem = nil
          }
        }
        .sheet(isPresented: $findingLine) {
          LyricFinder(lines: lines, go: seekLyric)
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .onChange(of: track.id) { _, _ in
          findingLine = false
          timingVisible = false
        }
        .fileImporter(isPresented: $importLyrics, allowedContentTypes: [.item]) { result in
          do {
            let file = try result.get()
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 2_000_000
            else { throw HomeError("Choose a timed lyrics file under 2 MB.") }
            let words = Timing.parse(
              try String(contentsOf: file, encoding: .utf8), duration: library.duration)
            guard !words.isEmpty else {
              throw HomeError("Choose a UTF-8 LRC file with timestamps.")
            }
            try JSONEncoder().encode(words).write(to: track.lyrics, options: .atomic)
            library.cueTask?.cancel()
            library.matchingTask?.cancel()
            library.matching = false
            library.fetchingLyrics = false
            library.readLyrics(track)
            karaoke = true
          } catch { problem = error.localizedDescription }
        }.alert(
          "Lyrics", isPresented: Binding(get: { problem != nil }, set: { _ in problem = nil })
        ) {
          Button("OK") {}
        } message: {
          Text(problem ?? "")
        }
    }
  }
}
