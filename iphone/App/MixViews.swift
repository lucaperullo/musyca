import CryptoKit
import SwiftUI

/// Where the Library's pages lead.
enum LibraryRoute: Hashable {
  case playlists
  case playlist(UUID)
  case mix(String)
  /// A playlist of someone else at home
  case shared(UUID)
}

extension EnvironmentValues {
  /// The window has a column of its own for the playlists
  @Entry var sidebar = false
  @Entry var settingsShown: Binding<Bool> = .constant(false)
}

@MainActor
final class MixStore: ObservableObject {
  @Published private(set) var book = MixBook()
  @Published private(set) var making = false
  /// The one that gets new songs
  @Published private(set) var remaking: String?
  private let file = Track.directory.appendingPathComponent("mixes.json")
  private let started = Date()
  private var tried = Date.distantPast
  var mixes: [Mix] { book.mixes }

  init() {
    if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(MixBook.self, from: data) { book = saved }
  }

  private func keep(_ next: MixBook) {
    book = next
    try? JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// Once a day, and never in the way: not before the app has been up for 20 s.
  func makeIfDue(_ library: Library) async {
    guard !making, remaking == nil, Date().timeIntervalSince(started) >= 19 else { return }
    var maker = MixMaker(taste: library.taste, book: book)
    if book.made == MixMaker.day(Date(), .current) {
      if await maker.follow() { keep(maker.book) }
      return
    }
    // After a try without YouTube, not again for a while.
    guard !maker.taste.empty, Date().timeIntervalSince(tried) > 1800 else { return }
    making = true
    defer { making = false }
    tried = Date()
    keep(await maker.make())
  }

  func remake(_ id: String, _ library: Library) async {
    guard !making, remaking == nil else { return }
    remaking = id
    defer { remaking = nil }
    var maker = MixMaker(taste: library.taste, book: book)
    let next = await maker.remake(id)
    keep(maker.book)
    if next == nil {
      library.player.show(
        MusicNotice(
          title: "No new songs for it now", detail: maker.failed ? "YouTube couldn’t be reached." : "Try again tomorrow.",
          icon: MusicNotice.warning))
    }
  }
}

extension Library {
  var taste: Taste {
    let own = playlists.lists.flatMap(\.tracks)
    let out = (tracks + own + plays.compactMap(\.song)).filter(unwelcome).map(\.id)
    return Taste(
      favourites: favourites.songs, plays: plays, own: own, library: tracks, hidden: discovery.hidden.union(out))
  }
  /// A mix as it is shown: hidden songs never appear.
  func shown(_ mix: Mix) -> Playlist {
    let hidden = discovery.hidden
    return Playlist(name: mix.name, tracks: resolved(mix.tracks.filter { !hidden.contains($0.id) && !unwelcome($0) }))
  }
  /// The mix as its cover shows it, one picture each.
  func face(_ mix: Mix) -> Playlist {
    let faces = MixMaker.faces(mixes.mixes.map { shown($0).tracks })
    let song = mixes.mixes.firstIndex { $0.id == mix.id }.flatMap { faces[$0] }
    return Playlist(name: mix.name, tracks: song.map { [$0] } ?? [])
  }
  /// The mixes as the others at home get them, each always under the same id.
  var mixesToShare: [Playlist] {
    guard hasMixes else { return [] }
    return mixes.mixes.map { mix in
      var list = shown(mix)
      let mark = Array(SHA256.hash(data: Data((HomeJoin.device() + mix.id).utf8)))
      list.id = mark.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
      list.name = String(list.name.prefix(80))
      list.detail = String(mix.why.prefix(280))
      return list
    }.filter { !$0.tracks.isEmpty }
  }
  var hasMixes: Bool { !mixes.mixes.isEmpty && !(favourites.songs.isEmpty && plays.isEmpty) }
}

/// A mix looks like one large record in the app's own colours. Its name stands below, where nothing disturbs it.
struct MixCover: View {
  let list: Playlist
  var radius: CGFloat = 16
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    PlaylistCover(list: list, radius: radius)
      .overlay {
        LinearGradient(
          colors: [Color(red: 1, green: 0.37, blue: 0.31).opacity(0.3), Color(red: 0.75, green: 0.08, blue: 0.56).opacity(0.26)],
          startPoint: .topLeading, endPoint: .bottomTrailing
        ).clipShape(shape)
      }
      .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.6) }
  }
}

struct MixShelf: View {
  @ObservedObject var library: Library
  @ObservedObject var mixes: MixStore
  @Environment(\.sidebar) private var roomy
  var body: some View {
    if library.hasMixes {
      let side: CGFloat = roomy ? 190 : 162
      Text("Made for you").font(.title2.bold()).padding(.top, 13).padding(.bottom, 8)
        .accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(mixes.mixes) { mix in
            NavigationLink(value: LibraryRoute.mix(mix.id)) {
              ShelfCard(name: mix.name, detail: mix.why, side: side) { MixCover(list: library.face(mix)) }
            }.buttonStyle(TouchFeedback())
          }
        }.scrollTargetLayout()
      }.responsiveScroll().scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent).padding(.horizontal, -20)
    }
  }
}

/// A cover on a shelf with what it is below, in letters that can be read on every background.
struct ShelfCard<Picture: View>: View {
  let name: String
  let detail: String
  var side: CGFloat = 148
  @ViewBuilder var picture: () -> Picture
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      picture().padding(.bottom, 6)
      Text(name).font(.body.weight(.semibold)).foregroundStyle(.primary)
      Text(detail).font(.footnote).foregroundStyle(.primary.opacity(0.74))
    }.lineLimit(2).multilineTextAlignment(.leading).frame(width: side, alignment: .leading).contentShape(.rect)
      .accessibilityElement(children: .ignore).accessibilityLabel("\(name). \(detail)")
  }
}

/// A playlist to look at and play, not to change: a mix, or a list of someone else at home.
struct ListPage<Picture: View, Actions: View>: View {
  let list: Playlist
  /// Under the name
  let detail: String
  @ObservedObject var library: Library
  @Binding var expanded: Bool
  @ViewBuilder var picture: () -> Picture
  @ViewBuilder var actions: () -> Actions

  private func start(_ item: Track, _ items: [Track]) {
    Task {
      await library.start(item, in: items)
      if library.current?.id == item.id { expanded = true }
    }
  }

  var body: some View {
    let items = list.tracks
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        VStack(spacing: 8) {
          picture().frame(width: 200, height: 200)
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6).padding(.bottom, 10)
          Text(list.name).font(.system(.title, design: .rounded, weight: .bold))
          if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.primary.opacity(0.74)) }
          Text(list.countText + " · " + list.duration).font(.footnote.weight(.medium)).foregroundStyle(.primary.opacity(0.74))
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).pageBar {}.padding(.bottom, 18)
        PlayActions(songs: items, start: start).padding(.bottom, 12)
        HStack(spacing: 24) {
          Button("Keep", systemImage: "plus.circle") {
            if library.playlists.save(Playlist(name: String(list.name.prefix(80)), tracks: items)) {
              library.player.show(MusicNotice(title: "Kept as a playlist", detail: list.name, icon: "music.note.list"))
            }
          }
          actions()
        }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 42)
        ForEach(items) { track in
          MusicRow(
            song: track, current: library.current?.id == track.id, playing: library.playing,
            action: { start(track, items) }
          ) {
            FavouriteButton(track, library: library)
          }.contextMenu { QueueActions(track: track, library: library) }
        }
      }.padding(.horizontal, 20).padding(.bottom, 30)
    }.responsiveScroll().pageWash(items.first).systemBar()
  }
}

struct MixDetail: View {
  let id: String
  @ObservedObject var library: Library
  @ObservedObject var mixes: MixStore
  @Binding var expanded: Bool

  var body: some View {
    if let mix = mixes.mixes.first(where: { $0.id == id }) {
      ListPage(list: library.shown(mix), detail: mix.why, library: library, expanded: $expanded) {
        MixCover(list: library.face(mix), radius: 20)
      } actions: {
        if mixes.remaking == id {
          ProgressView()
        } else {
          Button("New songs", systemImage: "arrow.clockwise") { Task { await mixes.remake(id, library) } }
            .disabled(mixes.making)
        }
      }
    } else {
      ContentUnavailableView("This mix is gone", systemImage: "music.note.list")
        .toolbar(.visible, for: .navigationBar)
    }
  }
}

struct SharedDetail: View {
  let id: UUID
  @ObservedObject var library: Library
  @ObservedObject var store: PlaylistStore
  @Binding var expanded: Bool

  var body: some View {
    if let (list, by) = store.shared(id) {
      let shown = Playlist(id: list.id, name: list.name, tracks: library.resolved(list.tracks))
      ListPage(list: shown, detail: list.detail.isEmpty ? "From \(by)" : "\(list.detail)\nFrom \(by)", library: library, expanded: $expanded) {
        PlaylistCover(list: shown, radius: 20)
      } actions: {}
    } else {
      ContentUnavailableView("This playlist is gone", systemImage: "music.note.list")
        .toolbar(.visible, for: .navigationBar)
    }
  }
}

/// What the others at home listen to: one shelf for each of them.
struct HouseShelves: View {
  @ObservedObject var store: PlaylistStore
  @Environment(\.sidebar) private var roomy
  var body: some View {
    // A wide window has them in its own column.
    if !roomy {
      ForEach(store.members) { member in
        Text("From \(member.name)").font(.title2.bold()).lineLimit(1).padding(.top, 13).padding(.bottom, 8)
          .accessibilityAddTraits(.isHeader)
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 14) {
            ForEach(member.all) { list in
              NavigationLink(value: LibraryRoute.shared(list.id)) {
                ShelfCard(name: list.name, detail: list.countText + " · " + list.duration) { PlaylistCover(list: list) }
              }.buttonStyle(TouchFeedback())
            }
          }.scrollTargetLayout()
        }.responsiveScroll().scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
          .contentMargins(.horizontal, 20, for: .scrollContent).padding(.horizontal, -20)
      }
    }
  }
}
