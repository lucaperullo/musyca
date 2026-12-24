import SwiftUI

extension Library {
  /// Dislikes with what this person likes set against them, as it is now
  private func weighed(_ value: Dislikes) -> Dislikes {
    var value = value
    value.love = Dictionary(
      taste.artists.map { (RadioMix.normal($0.name), min(12, $0.points)) }, uniquingKeysWith: { a, _ in a })
    return value
  }
  func weighDislikes() {
    guard !dislikes.empty || !dislikes.skips.isEmpty else { return }
    dislikes = weighed(dislikes)
  }
  /// A song that never comes up by itself. A favourite may, unless this person disliked that very song.
  func unwelcome(_ song: Track) -> Bool {
    neverSuggested(song) && (!favourites.contains(song) || dislikes.contains(song.id))
  }
  func neverSuggested(_ song: Track) -> Bool {
    if let known = verdicts[song.id] { return known }
    let answer = dislikes.never(song)
    verdicts[song.id] = answer
    return answer
  }

  func dislike(_ song: Track) {
    guard !song.episode else { return }
    let before = dislikes, liked = favourites.contains(song)
    if liked { heart(song) }
    var next = weighed(dislikes)
    next.add(song)
    dislikes = next
    DiscoveryTaste.learn(song, .hide)
    Task { await leaveOut() }
    let gone = next.weight("", title: "", artist: song.artist) >= Dislikes.never
    player.show(
      MusicNotice(
        title: gone ? "No more \(song.artist)" : "It won’t come up again",
        detail: gone ? "You disliked several of these" : "Songs like it come up less", icon: "hand.thumbsdown.fill",
        cover: song, action: "Undo",
        run: { [weak self] in
          guard let self else { return }
          dislikes = before
          if liked && !favourites.contains(song) { heart(song) }
        }))
    // Its kind: what YouTube would play after it
    Task {
      var video = song.video
      if video == nil { video = try? await Catalog.find(StandIn.query(song)).first }
      guard let video, let kin = try? await Catalog.neighbours(of: video), dislikes.contains(song.id) else { return }
      dislikes.learn(song.id, kin: kin)
    }
  }

  func turnOff(_ song: Track) {
    let before = dislikes
    dislikes.turnOff(song.artist)
    Task { await leaveOut() }
    player.show(
      MusicNotice(
        title: "No more \(song.artist)", detail: "Allow it again in Settings", icon: "hand.thumbsdown.fill", cover: song,
        action: "Undo", run: { [weak self] in self?.dislikes = before }))
  }

  private func heart(_ song: Track) {
    _ = try? favourites.toggle(song)
    Task { await favourites.flush(self) }
  }

  /// What is unwelcome now leaves the queue here. The song that plays gives way to the next.
  private func leaveOut() async {
    // In a list the person chose, only the disliked songs themselves
    let fromApp = discovery.following
    func goes(_ song: Track) -> Bool { fromApp ? unwelcome(song) : dislikes.contains(song.id) }
    if remoteTrack != nil {
      if let song = current, goes(song) { await command(playbackQueue.count > currentIndex + 1 ? "next" : "stop") }
      return
    }
    player.leaveOut(goes)
  }
}

struct DislikeButton: View {
  @ObservedObject var library: Library
  let song: Track
  var compact = false
  var body: some View {
    if !song.episode {
      let on = library.dislikes.contains(song.id)
      Button { if on { library.dislikes.remove(song.id) } else { library.dislike(song) } } label: {
        Image(systemName: on ? "hand.thumbsdown.fill" : "hand.thumbsdown")
          .font(.system(size: compact ? 15 : 18, weight: .medium)).contentTransition(.symbolEffect(.replace))
          .frame(width: compact ? 32 : 38, height: 44).contentShape(.rect)
      }.buttonStyle(TouchFeedback()).accessibilityLabel(on ? "Disliked" : "Dislike").help("Dislike")
    }
  }
}

/// In every song menu
struct DislikeActions: View {
  let song: Track
  let library: Library
  var body: some View {
    if !song.episode {
      if library.dislikes.contains(song.id) {
        Button("Allow this song again", systemImage: "hand.thumbsup") { library.dislikes.remove(song.id) }
      } else {
        Button("Dislike", systemImage: "hand.thumbsdown") { library.dislike(song) }
      }
      if !song.artist.isEmpty && song.artist != "Unknown artist" {
        Button("Never suggest \(song.artist)", systemImage: "person.slash") { library.turnOff(song) }
      }
    }
  }
}

/// Settings: what was disliked, and the way back
struct DislikeSettings: View {
  @ObservedObject var library: Library
  @State private var open = false
  private var summary: String {
    let songs = library.dislikes.songs.count, artists = library.dislikes.artists.count
    let parts = [
      songs == 0 ? nil : songs == 1 ? "1 song" : "\(songs) songs",
      artists == 0 ? nil : artists == 1 ? "1 artist" : "\(artists) artists",
    ].compactMap { $0 }
    return parts.isEmpty ? "Nothing yet · Use the thumb beside a song" : parts.joined(separator: " and ")
  }
  var body: some View {
    SettingsLine(label: "Disliked", detail: summary) {
      if !library.dislikes.empty {
        SettingsPill(open ? "Hide" : "Show") { withAnimation(.smooth(duration: 0.25)) { open.toggle() } }
      }
    }
    if open {
      ForEach(library.dislikes.artists.sorted { $0.value < $1.value }, id: \.key) { artist in
        SettingsRule()
        SettingsLine(label: artist.value, detail: "Artist") {
          SettingsPill("Allow") { library.dislikes.turnOn(artist.value) }
        }
      }
      ForEach(library.dislikes.songs.prefix(60)) { song in
        SettingsRule()
        SettingsLine(label: song.title, detail: song.artist) { SettingsPill("Allow") { library.dislikes.remove(song.id) } }
      }
    }
  }
}
