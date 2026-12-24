import SwiftUI

enum LyricSize: String, CaseIterable {
  case small = "Small", medium = "Medium", large = "Large"
  static let setting = "lyricSize"
  var points: CGFloat { self == .small ? 23 : self == .large ? 39 : 30 }
}

private enum Section: String, CaseIterable, Identifiable {
  case look = "Look", sound = "Sound and lyrics", tv = "TV", home = "Home", library = "Library", keys = "Shortcuts", about = "About"
  var id: Self { self }
  var icon: String {
    switch self {
    case .look: "paintpalette.fill"
    case .sound: "speaker.wave.2.fill"
    case .tv: "tv"
    case .home: "hifispeaker.2.fill"
    case .library: "externaldrive.fill"
    case .keys: "keyboard"
    case .about: "info.circle.fill"
    }
  }
  var colour: Color {
    switch self {
    case .look: Color(red: 1, green: 0.18, blue: 0.42)
    case .sound: .orange
    case .tv: .indigo
    case .home: .teal
    case .library: .blue
    case .keys: .gray
    case .about: .purple
    }
  }
  static var shown: [Section] {
    #if targetEnvironment(macCatalyst)
    allCases
    #else
    allCases.filter { $0 != .keys }
    #endif
  }
}

/// Settings. On the Mac a pane of glass over the open page, with the sections beside it. On the phone
/// a sheet, with the sections along the top.
struct SettingsPane: View {
  @ObservedObject var library: Library
  @ObservedObject var room: Speakers
  @ObservedObject var hearts: Favourites
  let close: () -> Void
  #if targetEnvironment(macCatalyst)
  static let device = "Mac"
  #else
  static let device = "iPhone"
  #endif
  @SceneStorage("settingsSection") private var section = Section.look
  @Namespace private var marks
  @Environment(\.accessibilityReduceMotion) private var reduced

  private func choose(_ next: Section) {
    withAnimation(reduced ? nil : .spring(duration: 0.38, bounce: 0.18)) { section = next }
  }
  private func showTV(_ wanted: Bool) {
    guard wanted else { return }
    section = .tv
    library.choosingTV = false
  }
  private func showHome(_ wanted: Bool) {
    guard wanted else { return }
    section = .home
    library.choosingHome = false
  }
  private var page: some View {
    ScrollView {
      Group {
        switch section {
        case .look: LookSettings(library: library, close: close)
        case .sound: SoundSettings(library: library)
        case .tv: TVSettings(library: library, player: library.player)
        case .home: HomeSettings(library: library, room: room, nearby: library.nearby)
        case .library: LibrarySettings(library: library, room: room, hearts: hearts, lists: library.playlists)
        case .keys: KeySettings()
        case .about: AboutSettings(library: library, close: close)
        }
      }
      .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
      .padding(.bottom, 26)
      .id(section).transition(.opacity.combined(with: .offset(y: 9)))
    }
    .scrollDismissesKeyboard(.immediately).scrollBounceBehavior(.basedOnSize)
  }
  private func badge(_ item: Section, _ size: CGFloat) -> some View {
    Image(systemName: item.icon).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(item.colour.gradient, in: .rect(cornerRadius: size * 0.32, style: .continuous))
  }

  #if targetEnvironment(macCatalyst)
  var body: some View {
    GeometryReader { area in
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Settings").font(.system(size: 25, weight: .bold, design: .rounded)).tracking(-0.8)
            .padding(.horizontal, 8).padding(.bottom, 13).accessibilityAddTraits(.isHeader)
          ForEach(Section.shown) { item in
            Button { choose(item) } label: {
              HStack(spacing: 11) {
                badge(item, 28)
                Text(item.rawValue).font(.system(size: 13.5, weight: .medium))
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 9).frame(height: 42).contentShape(.rect)
              .background {
                if section == item {
                  RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.13))
                    .matchedGeometryEffect(id: "here", in: marks)
                }
              }
            }.buttonStyle(.plain).accessibilityAddTraits(section == item ? .isSelected : [])
          }
          Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 22, leading: 14, bottom: 16, trailing: 12)).frame(width: 212)
        .background(.white.opacity(0.035))
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.09)).frame(width: 0.5) }
        page.contentMargins(.top, 22, for: .scrollContent).padding(.horizontal, 26)
      }
      .overlay(alignment: .topTrailing) {
        Button(action: close) {
          Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
            .background(.white.opacity(0.12), in: .circle)
        }.buttonStyle(TouchFeedback()).padding(16).help("Done").accessibilityLabel("Done")
          .keyboardShortcut(.cancelAction)
      }
      .clipShape(.rect(cornerRadius: 30, style: .continuous))
      .glassEffect(.regular.tint(Color(red: 0.09, green: 0.055, blue: 0.08).opacity(0.62)), in: .rect(cornerRadius: 30, style: .continuous))
      .frame(width: min(790, area.size.width - 52), height: min(570, area.size.height - 40))
      .shadow(color: .black.opacity(0.4), radius: 40, y: 18)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .foregroundStyle(.white).environment(\.colorScheme, .dark).tint(.pink)
    .onChange(of: library.choosingTV, initial: true) { _, wanted in showTV(wanted) }
    .onChange(of: library.choosingHome, initial: true) { _, wanted in showHome(wanted) }
  }
  #else
  @State private var bannerVisible = false
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Settings").font(.system(size: 32, weight: .bold, design: .rounded)).tracking(-1)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button(action: close) { GlassIcon(icon: "xmark") }.buttonStyle(TouchFeedback()).accessibilityLabel("Done")
      }
      .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
      .opacity(bannerVisible ? 0 : 1).allowsHitTesting(!bannerVisible)
      ScrollViewReader { reader in
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(Section.shown) { item in
              Button { choose(item) } label: {
                HStack(spacing: 8) {
                  badge(item, 26)
                  Text(item.rawValue).font(.system(size: 14, weight: .semibold))
                }
                .padding(.leading, 7).padding(.trailing, 14).frame(height: 42).contentShape(.capsule)
                .background {
                  Capsule().fill(.white.opacity(0.07))
                  if section == item {
                    Capsule().fill(.white.opacity(0.15)).matchedGeometryEffect(id: "here", in: marks)
                  }
                }
              }.buttonStyle(TouchFeedback()).id(item).accessibilityAddTraits(section == item ? .isSelected : [])
            }
          }.padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .onChange(of: section, initial: true) { _, item in
          withAnimation(reduced ? nil : .smooth(duration: 0.3)) { reader.scrollTo(item, anchor: .center) }
        }
      }
      page.contentMargins(.top, 20, for: .scrollContent).padding(.horizontal, 20)
    }
    .background { SettingsWash() }
    .onChange(of: library.choosingTV, initial: true) { _, wanted in showTV(wanted) }
    .onChange(of: library.choosingHome, initial: true) { _, wanted in showHome(wanted) }
    .onReceive(library.player.$musicNotice) { notice in
      withAnimation(.easeOut(duration: 0.16)) { bannerVisible = notice != nil }
    }
    .overlay(alignment: .top) { NoticeLayer(player: library.player) }
    .preferredColorScheme(.dark).tint(.pink).presentationDragIndicator(.visible)
    .presentationCornerRadius(34).presentationBackground(.clear)
  }
  #endif
}

// MARK: - Pieces

struct SettingsHeading: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.system(size: 17, weight: .semibold)).padding(.leading, 2).padding(.bottom, 10)
      .accessibilityAddTraits(.isHeader)
  }
}

struct SettingsNote: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(.init(text)).font(.system(size: 12.5)).foregroundStyle(.secondary).tint(.white)
      .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3).padding(.top, 10)
  }
}

struct SettingsLine<Side: View>: View {
  let label: String
  var detail = ""
  @ViewBuilder let side: () -> Side
  var body: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 3) {
        Text(label).font(.system(size: 15, weight: .medium))
        if !detail.isEmpty { Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary) }
      }.fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      side()
    }.padding(.vertical, 10).frame(minHeight: 58)
  }
}

struct SettingsChoice: View {
  let label: String
  var detail = ""
  @Binding var on: Bool
  var body: some View {
    SettingsLine(label: label, detail: detail) {
      Toggle("", isOn: $on).labelsHidden().toggleStyle(.switch).tint(.pink)
    }
    .contentShape(.rect).onTapGesture { on.toggle() }
    .accessibilityElement(children: .combine)
  }
}

struct SettingsPill: View {
  let label: String
  var icon: String?
  let action: () -> Void
  init(_ label: String, icon: String? = nil, action: @escaping () -> Void) {
    self.label = label
    self.icon = icon
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
        Text(label)
      }.font(.system(size: 13.5, weight: .semibold)).padding(.horizontal, 15).frame(height: 34)
        .background(.white.opacity(0.13), in: .capsule).contentShape(.capsule)
    }.buttonStyle(TouchFeedback())
  }
}

struct SettingsRule: View {
  var body: some View { Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5) }
}

/// Equal choices on a pill that slides between them.
struct SettingsSwitch<Value: Hashable>: View {
  let options: [(value: Value, name: String)]
  let value: Value
  let choose: (Value) -> Void
  @Namespace private var marks
  var body: some View {
    HStack(spacing: 0) {
      ForEach(options, id: \.value) { item in
        Button { choose(item.value) } label: {
          Text(item.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 36).contentShape(.capsule)
            .background {
              if value == item.value {
                Capsule().fill(.white.opacity(0.19)).matchedGeometryEffect(id: "here", in: marks)
              }
            }
        }.buttonStyle(.plain).accessibilityAddTraits(value == item.value ? .isSelected : [])
      }
    }
    .padding(4).background(.white.opacity(0.07), in: .capsule)
    .overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.7) }
    .animation(.spring(duration: 0.36, bounce: 0.2), value: value)
  }
}

extension View {
  func panel() -> some View {
    padding(.horizontal, 16).background(.white.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.7) }
  }
}

private struct SettingsWash: View {
  var body: some View {
    ZStack {
      Color(white: 0.065)
      RadialGradient(
        colors: [Color(red: 0.35, green: 0.09, blue: 0.19), .clear], center: .topLeading,
        startRadius: 0, endRadius: 410)
      RadialGradient(
        colors: [Color(red: 0.06, green: 0.23, blue: 0.30), .clear], center: .topTrailing,
        startRadius: 0, endRadius: 380)
    }.ignoresSafeArea()
  }
}

// MARK: - Look

/// The app in miniature, in the colours it has now.
private struct Miniature: View {
  let queue: Bool
  let track: Track?
  private func lines(_ count: Int, first: Color) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(0..<count, id: \.self) { i in
        Capsule().fill(i == 0 ? first : .white.opacity(0.3)).frame(width: i == 0 ? 34 : nil, height: 4).padding(.bottom, 7)
      }
      Spacer(minLength: 0)
    }.padding(9)
  }
  var body: some View {
    VStack(spacing: 5) {
      Capsule().fill(.white.opacity(0.16)).frame(width: 62, height: 7)
      HStack(spacing: 5) {
        lines(4, first: .pink).background(.black.opacity(0.55), in: .rect(cornerRadius: 6))
        if queue { lines(3, first: .white.opacity(0.5)).frame(width: 56).background(.white.opacity(0.14), in: .rect(cornerRadius: 6)) }
      }
      RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.14)).frame(height: 13)
    }
    .padding(7).frame(height: 116).frame(maxWidth: .infinity)
    .background { AlbumWash(track: track, immersive: true).overlay(.black.opacity(0.3)) }
    .clipShape(.rect(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
  }
}

private struct Picture<Content: View>: View {
  let label: String
  let on: Bool
  let action: () -> Void
  @ViewBuilder let content: () -> Content
  var body: some View {
    Button(action: action) {
      VStack(spacing: 10) {
        content()
        Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.72))
          .frame(maxWidth: .infinity)
      }
      .padding(EdgeInsets(top: 11, leading: 11, bottom: 12, trailing: 11))
      .background(.white.opacity(on ? 0.1 : 0.05), in: .rect(cornerRadius: 20, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(on ? Color.pink : .white.opacity(0.1), lineWidth: on ? 1.7 : 0.7)
      }
    }.buttonStyle(TouchFeedback()).accessibilityAddTraits(on ? .isSelected : [])
  }
}

private struct LookSettings: View {
  @ObservedObject var library: Library
  let close: () -> Void
  @AppStorage("coverColours") private var colours = true
  /// The picture to show the colours of
  private var song: Track? { library.current ?? library.recent.first ?? library.tracks.first }
  #if targetEnvironment(macCatalyst)
  @AppStorage("showMacQueue") private var queue = true
  #endif
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      #if targetEnvironment(macCatalyst)
      SettingsHeading("Window")
      HStack(spacing: 14) {
        Picture(label: "Music and queue", on: queue) { queue = true } content: { Miniature(queue: true, track: song) }
        Picture(label: "Music only", on: !queue) { queue = false } content: { Miniature(queue: false, track: song) }
      }.padding(.bottom, 22)
      #endif
      SettingsHeading("Colours")
      HStack(spacing: 14) {
        Picture(label: "From the cover", on: colours) { withAnimation(.smooth(duration: 0.3)) { colours = true } } content: { Swatch(track: song, colourful: true) }
        Picture(label: "Plain", on: !colours) { withAnimation(.smooth(duration: 0.3)) { colours = false } } content: { Swatch(track: song, colourful: false) }
      }
      SettingsNote(colours ? "Pages and the player take on the colours of the song’s picture." : "Pages and the player stay grey, whatever plays.")
      VStack(spacing: 0) {
        SettingsLine(label: "Launch animation", detail: "The groove that opens \(Edition.name)") {
          SettingsPill("Watch it", icon: "play.fill") { replay(library, close) }
        }
      }.panel().padding(.top, 16)
    }
  }
}

/// A song's picture on the colours it gives, or on grey.
private struct Swatch: View {
  let track: Track?
  let colourful: Bool
  var body: some View {
    ZStack {
      AlbumWash(track: track, immersive: true, colourful: colourful)
      if let track {
        Cover(track: track, radius: 9).frame(width: 54, height: 54).shadow(color: .black.opacity(0.35), radius: 8, y: 4)
      } else {
        Image(systemName: "music.note").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
      }
    }
    .frame(height: 84).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 12, style: .continuous))
    .accessibilityHidden(true)
  }
}

@MainActor private func replay(_ library: Library, _ close: () -> Void) {
  close()
  // Once the sheet has gone
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { library.replaying = true }
}

// MARK: - Sound and lyrics

private struct SoundSettings: View {
  @ObservedObject var library: Library
  @AppStorage(OpeningSound.setting) private var launchSound = true
  @AppStorage(LyricSize.setting) private var size = LyricSize.medium
  @AppStorage("lyricsOnline") private var online = true
  @AppStorage("continuousDiscovery") private var continuous = true
  @AppStorage("podcasts") private var podcasts = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("Sound")
      VStack(spacing: 0) { SettingsChoice(label: "Launch sound", detail: "A soft chime when \(Edition.name) opens", on: $launchSound) }.panel()
      SettingsHeading("Lyrics").padding(.top, 24)
      (Text("Leave the porch ") + Text("light on").foregroundStyle(.white.opacity(0.42)))
        .font(.system(size: size.points, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity).frame(height: 88).padding(.horizontal, 14)
        .background(.black.opacity(0.22), in: .rect(cornerRadius: 20, style: .continuous))
        .animation(.spring(duration: 0.4, bounce: 0.2), value: size).padding(.bottom, 12)
        .accessibilityHidden(true)
      SettingsSwitch(options: LyricSize.allCases.map { ($0, $0.rawValue) }, value: size) { size = $0 }
      VStack(spacing: 0) { SettingsChoice(label: "Look for lyrics online", detail: Edition.lyrics, on: $online) }.panel().padding(.top, 14)
      SettingsHeading("Search").padding(.top, 24)
      VStack(spacing: 0) { SettingsChoice(label: "Podcasts", detail: "Search also finds shows and episodes", on: $podcasts) }.panel()
      SettingsHeading("Discover").padding(.top, 24)
      VStack(spacing: 0) {
        SettingsChoice(label: "Keep the music coming", detail: "Adds new songs as you get to the end of the mix", on: $continuous)
        SettingsRule()
        DislikeSettings(library: library)
      }.panel()
    }
  }
}

// MARK: - Library

private struct LibrarySettings: View {
  @ObservedObject var library: Library
  @ObservedObject var room: Speakers
  @ObservedObject var hearts: Favourites
  @ObservedObject var lists: PlaylistStore
  @AppStorage("offlineNotices") private var downloads = true
  @State private var clearing = false
  private func count(_ number: Int, _ label: String) -> some View {
    VStack(spacing: 4) {
      Text("\(number)").font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 14)
    .background(.white.opacity(0.06), in: .rect(cornerRadius: 18, style: .continuous))
    .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.7) }
    .accessibilityElement(children: .combine)
  }
  var body: some View {
    let saved = library.tracks.filter(\.saved)
    let minutes = Int(saved.reduce(0) { $0 + $1.seconds } / 60)
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("On this \(SettingsPane.device)")
      HStack(spacing: 10) {
        count(saved.count, "songs")
        count(hearts.songs.count, "favourites")
        count(lists.lists.count, "playlists")
        count(minutes < 600 ? minutes : minutes / 60, minutes < 600 ? "minutes" : "hours")
      }
      if library.online && !library.localHostOnly {
        SettingsHeading("Offline").padding(.top, 24)
        VStack(spacing: 0) {
          SettingsLine(label: "Prepare for a trip", detail: library.tripStatus) {
            SettingsPill(library.tripRunning ? "Stop" : "Save", icon: library.tripRunning ? "stop.fill" : "airplane") { library.prepareTrip() }
          }
          SettingsRule()
          SettingsChoice(label: "Tell me about offline saves", detail: "\(room.snapshot?.saved?.count ?? 0) songs saved at home", on: $downloads)
        }.panel()
      }
      VStack(spacing: 0) {
        SettingsLine(
          label: "Listening history",
          detail: library.recent.isEmpty ? "Nothing yet" : "\(library.recent.count) \(library.recent.count == 1 ? "song" : "songs"), kept only here"
        ) {
          SettingsPill("Clear") { clearing = true }.disabled(library.recent.isEmpty && library.plays.isEmpty)
            .opacity(library.recent.isEmpty && library.plays.isEmpty ? 0.4 : 1)
        }
      }.panel().padding(.top, 14)
      SettingsNote("Your history stays on this \(SettingsPane.device). Discover asks YouTube Music for songs like the ones you love.")
    }
    .confirmationDialog("Clear your listening history?", isPresented: $clearing, titleVisibility: .visible) {
      Button("Clear History", role: .destructive) { library.forgetHistory() }
    } message: {
      Text("Your songs and favourites stay.")
    }
  }
}

// MARK: - Shortcuts

private struct KeySettings: View {
  private let list: [(String, [String])] = [
    ("Play or pause", ["Space"]), ("Next song", ["⌘", "→"]), ("Previous song", ["⌘", "←"]),
    ("Now Playing", ["⌘", "L"]), ("Library, Discover, Favourites, Search", ["⌘", "1 – 4"]),
    ("Settings", ["⌘", ","]), ("Close", ["esc"]),
  ]
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("Shortcuts")
      VStack(spacing: 0) {
        ForEach(list.indices, id: \.self) { i in
          if i > 0 { SettingsRule() }
          HStack(spacing: 5) {
            Text(list[i].0).font(.system(size: 14, weight: .medium))
            Spacer()
            ForEach(list[i].1, id: \.self) { key in
              Text(key).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 8).frame(minWidth: 27, minHeight: 25)
                .background(.white.opacity(0.12), in: .rect(cornerRadius: 8, style: .continuous))
            }
          }.frame(minHeight: 47)
        }
      }.panel()
      SettingsNote("The play, next and previous keys of your keyboard (F8, F9 and F7) work too, even when \(Edition.name) is in the background.")
    }
  }
}

// MARK: - About

/// The groove from the launch, drawn again each time it is shown.
private struct Mark: View {
  @State private var drawn = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    ZStack {
      ForEach(0..<3, id: \.self) { i in
        Groove(offset: MarkShape.pitch * Double(1 - i)).trim(from: 0, to: drawn || reduced ? 1 : 0)
          .stroke(
            LinearGradient(
              colors: MarkShape.glow.map { Color(red: Double($0 >> 16 & 255) / 255, green: Double($0 >> 8 & 255) / 255, blue: Double($0 & 255) / 255) },
              startPoint: .topLeading, endPoint: .bottomTrailing),
            style: StrokeStyle(lineWidth: 150 * MarkShape.line / (MarkShape.right - MarkShape.left), lineCap: .round))
          .animation(.timingCurve(0.5, 0.05, 0.2, 1, duration: 1.1).delay(Double(i) * 0.05), value: drawn)
      }
    }
    .frame(width: 142, height: 142 * (MarkShape.foot - MarkShape.crown + 2 * MarkShape.pitch) / (6 * MarkShape.turn + 2 * MarkShape.pitch))
    .onAppear { drawn = true }.accessibilityHidden(true)
  }
  private struct Groove: Shape {
    let offset: Double
    func path(in rect: CGRect) -> Path {
      let turn = MarkShape.turn, wide = 6 * turn + 2 * MarkShape.pitch
      let left = -3 * turn - MarkShape.pitch, k = rect.width / wide
      func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + (x - left) * k, y: rect.minY + (y - MarkShape.crown + MarkShape.pitch) * k) }
      let up = turn + offset, down = turn - offset, arch = MarkShape.crown + turn, bowl = MarkShape.foot - turn
      var p = Path()
      p.move(to: at(-3 * turn - offset, MarkShape.foot))
      p.addLine(to: at(-3 * turn - offset, arch))
      p.addArc(center: at(-2 * turn, arch), radius: up * k, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
      p.addLine(to: at(-turn + offset, bowl))
      p.addArc(center: at(0, bowl), radius: down * k, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
      p.addLine(to: at(turn - offset, arch))
      p.addArc(center: at(2 * turn, arch), radius: up * k, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
      p.addLine(to: at(3 * turn + offset, MarkShape.foot))
      return p
    }
  }
}

private struct AboutSettings: View {
  @ObservedObject var library: Library
  let close: () -> Void
  private var version: String {
    let info = Bundle.main.infoDictionary
    return "Version \(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
  }
  var body: some View {
    VStack(spacing: 7) {
      Button { replay(library, close) } label: { Mark().padding(.horizontal, 16).padding(.vertical, 12) }
        .buttonStyle(TouchFeedback()).accessibilityLabel("Watch the launch animation")
      Text(Edition.name).font(.system(size: 21, weight: .bold, design: .rounded))
      Text(version).font(.system(size: 13)).foregroundStyle(.secondary)
      HStack(spacing: 8) {
        ForEach(Edition.links, id: \.name) { link in
          Link(link.name, destination: URL(string: link.address)!)
            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 34)
            .background(.white.opacity(0.1), in: .capsule).buttonStyle(.plain)
        }
      }.padding(.vertical, 9)
      ForEach(Edition.about, id: \.self) { text in
        Text(.init(text)).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
      }
      UpdateSettings()
    }.tint(.white).padding(.horizontal, 8).frame(maxWidth: .infinity)
  }
}
