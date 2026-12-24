import AVFoundation
import CryptoKit
import SwiftUI

extension Track {
  var sharedLyrics: URL { Self.directory.appendingPathComponent(key + ".shared.json") }
  var cachedSharedWords: [Word]? {
    guard let data = try? Data(contentsOf: sharedLyrics) else { return nil }
    if let map = try? JSONDecoder().decode(HomeAPI.CueMap.self, from: data) {
      return map.words.isEmpty ? nil : map.words
    }
    return try? JSONDecoder().decode([Word].self, from: data)
  }

  var cachedText: String? {
    guard let data = try? Data(contentsOf: sharedLyrics),
          let map = try? JSONDecoder().decode(HomeAPI.CueMap.self, from: data) else { return nil }
    return map.kind == "instrumental" ? "Instrumental" : map.plain
  }
  func cacheMap(_ map: HomeAPI.CueMap) {
    guard !map.words.isEmpty || map.kind == "instrumental" || map.plain?.isEmpty == false else { return }
    try? JSONEncoder().encode(map).write(to:sharedLyrics, options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
  }

  static func digest(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hash = SHA256()
    while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      hash.update(data: chunk)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  static func importFile(_ file: URL) async throws -> Track {
    let scope = file.startAccessingSecurityScopedResource()
    defer { if scope { file.stopAccessingSecurityScopedResource() } }
    let ext = file.pathExtension.lowercased()
    guard ["mp3", "m4a", "flac", "wav", "aac", "aif", "aiff", "alac"].contains(ext) else {
      throw HomeError("Choose MP3, M4A, FLAC, WAV, AAC or AIFF audio.")
    }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + "." + ext)
    defer { try? FileManager.default.removeItem(at: tmp) }
    var coordError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordError) { url in
      do {
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 256 * 1024 * 1024
        else {
          throw HomeError("Each song must be 256 MB or less.")
        }
        try FileManager.default.copyItem(at: url, to: tmp)
      } catch { copyError = error }
    }
    if let error = copyError ?? coordError { throw error }
    let asset = AVURLAsset(url: tmp)
    guard try await asset.load(.isPlayable),
      try await !asset.loadTracks(withMediaType: .audio).isEmpty
    else {
      throw HomeError("Choose a playable, unprotected song.")
    }
    let metadata = try await asset.load(.commonMetadata)
    let title = try? await metadata.first(where: { $0.commonKey == .commonKeyTitle })?.load(
      .stringValue)
    let artist = try? await metadata.first(where: { $0.commonKey == .commonKeyArtist })?.load(
      .stringValue)
    let duration = try await asset.load(.duration).seconds
    let track = Track(
      key: try digest(tmp), title: title ?? file.deletingPathExtension().lastPathComponent,
      artist: artist ?? "Unknown artist", ext: ext, seconds: duration.isFinite ? duration : 0,
      original: file.lastPathComponent, pending: true)
    if !track.saved { try FileManager.default.moveItem(at: tmp, to: track.url) }
    return track
  }

  func image() async -> UIImage? {
    await ArtworkStore.shared.load(self)
  }
  func decodeImage(large: Bool) async -> UIImage? {
    if let art = video?.art, art.scheme == "https" {
      let disk = UIImage(contentsOfFile: artworkFile.path)
      if let disk, !large || disk.size.width >= 480 { return disk }
      let original = art.absoluteString
      let bigger = original.replacingOccurrences(
        of: #"=w[0-9]+-h[0-9]+"#, with: "=w800-h800", options: .regularExpression)
      let url = large ? URL(string: bigger) ?? art : art
      if let (data, _) = try? await URLSession.shared.data(from: url),
        let image = UIImage(data: data)
      {
        return image
      }
      if let disk { return disk }
      if url != art, let (data, _) = try? await URLSession.shared.data(from: art) {
        return UIImage(data: data)
      }
      return nil
    }
    if !saved, let remote {
      if let cached = UIImage(contentsOfFile: artworkFile.path) { return cached }
      guard let data = try? await HomeAPI.shared.artwork(remote), let image = UIImage(data: data)
      else { return nil }
      try? data.write(to: artworkFile, options: .atomic)
      return image
    }
    guard saved, let items = try? await AVURLAsset(url: url).load(.commonMetadata),
      let data = try? await items.first(where: { $0.commonKey == .commonKeyArtwork })?.load(
        .dataValue)
    else { return nil }
    return await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 900, height: 900))
  }
}

enum Output: String, CaseIterable {
  case automatic = "Automatic"
  #if targetEnvironment(macCatalyst)
  case home = "Home server"
  case phone = "Mac"
  static let deviceIcon = "laptopcomputer"
  static let shortName = "Mac"
  static let speakers = "Home speakers"
  #else
  case home = "Home server"
  case phone = "iPhone"
  static let deviceIcon = "iphone"
  static let shortName = "Phone"
  static let speakers = "Home server"
  #endif
  /// In an output menu
  var label: String { self == .phone ? "This \(rawValue)" : self == .home ? Self.house : rawValue }
  /// The home under the name it has given itself
  static var house: String { UserDefaults.standard.string(forKey: "pairedHomeName") ?? home.rawValue }
  static var houseSpeakers: String { UserDefaults.standard.string(forKey: "pairedHomeName") ?? speakers }
}

@MainActor
final class Library: ObservableObject {
  @Published var tracks: [Track] = []
  @Published var recent: [Track] = []
  /// What was heard here, newest first
  @Published private(set) var plays: [Play] = []
  let mixes = MixStore()
  @Published var dislikes = Dislikes.load() {
    didSet {
      verdicts = [:]
      if dislikes != oldValue { dislikes.store() }
    }
  }
  /// `dislikes.never`, worked out once per song
  var verdicts: [String: Bool] = [:]
  private let playsFile = Track.directory.appendingPathComponent("plays.json")
  private var keepsPlays = true
  let outputHere = RoomOutput()
  @Published var joined = false { didSet { outputHere.join(joined) } }
  @Published var hereVolume = 0.18 { didSet { outputHere.volume(hereVolume) } }
  @Published var tripRunning = false
  @Published var tripStatus = "Favourites and lyrics · Automatic quality"
  var stopTrip = false
  @Published var online = false
  let localHostOnly = true
  @Published var busy: String?
  @Published var problem: String?
  @Published var notice: String?
  /// The launch once more, over the open app
  @Published var replaying = false
  @Published var route = Output.automatic
  @Published var remoteTrack: Track? {
    didSet { if remoteTrack == nil && joined { joined = false } }
  }
  var status: Status?
  @Published var untimed: String?
  @Published var words: [Word]?
  @Published var matching = false
  @Published var fetchingLyrics = false
  @Published var lyricFailure: String?
  var matchingTask: Task<Void, Never>?
  @Published var commandBusy = false {
    didSet { if commandBusy { asked = ProcessInfo.processInfo.systemUptime } }
  }
  /// When something was last asked of the home here
  private var asked: TimeInterval = 0
  @Published var checking = false
  let favourites = Favourites()
  let playlists = PlaylistStore()
  let speakers = Speakers()
  var syncingHearts = false
  var sharedCueVersion: Int64 = -1
  var readingCues = false
  var usingSharedCues = false
  var cueTask: Task<Void, Never>?
  var cueKey: String?
  let player = Player()
  /// Discover's feed. It outlives its page, so the music can go on while the page is away.
  private(set) lazy var discovery = DiscoveryFeed(self)
  /// The player asked for Settings at the TV section
  @Published var choosingTV = false
  /// A home asked for Settings at its own section
  @Published var choosingHome = false
  let nearby = Nearby()
  /// The launch is over: what is said now is seen
  @Published var opened = false
  let api = HomeAPI.shared
  private var queue: [Track] = []
  private var lastSpeakerContact: TimeInterval = 0
  /// The home has answered since it was last out of reach. When it has not, it is coming into reach.
  var reached = false
  /// The music is on its way from here to the home
  var handing: UUID?
  /// Online versions found for songs that only the home has
  var standIns: [String: Track] = [:]
  private let index = Track.directory.appendingPathComponent("library.json")
  var useHome: Bool { online && route != .phone }
  var current: Track? { remoteTrack ?? player.current }
  var playing: Bool { remoteTrack == nil ? player.playing : status?.playing == true }
  var duration: Double { remoteTrack?.seconds ?? player.duration }
  var elapsed: Double {
    guard remoteTrack != nil, let status else { return player.position }
    return duration > 0 ? min(duration, status.elapsed) : status.elapsed
  }

  func lostSpeakerContact() {
    if ProcessInfo.processInfo.systemUptime - lastSpeakerContact < 8 { return }
    online = false
    reached = false
    speakers.snapshot = nil
    if remoteTrack != nil {
      offerToGoOn()
      detachPlayer()
    }
  }

  /// The home went away while it played: the music can go on here, at the last second it was heard at.
  private func offerToGoOn() {
    guard route != .phone, let status, status.playing, let song = remoteTrack, song.video != nil || song.saved
    else { return }
    let list = resolved(Array(playbackQueue.dropFirst(currentIndex)))
    let heard = status.position + max(0, lastSpeakerContact - (status.anchor ?? lastSpeakerContact))
    let at = song.seconds > 0 ? min(song.seconds, heard) : heard
    player.show(
      MusicNotice(
        title: "\(homeName) is out of reach", detail: "The music can go on here", icon: "wifi.slash",
        action: "Play here", run: { Task { await self.goOn(list, at: at) } }))
  }

  func detachPlayer() {
    joined = false
    guard remoteTrack != nil else { return }
    matchingTask?.cancel()
    cueTask?.cancel()
    readingCues = false
    remoteTrack = nil
    status = nil
    #if targetEnvironment(macCatalyst)
    keysHere = false
    if let song = resumable { player.show(song, playing: false) }
    #endif
    words = nil
    queue = []
    fetchingLyrics = false
    matching = false
  }

  init() {
    OnlineAudio.plays = { [weak self] in self?.useHome != true && self?.player.television == nil }
    player.played = { [weak self] play in self?.heard(play) }
    player.trackChanged = { [weak self] song, token in
      self?.staysHere(song)
      self?.lyrics(for: song, token: token)
    }
    player.replaced = { [weak self] in self?.discovery.replaced() }
    // After the change has settled: the feed may add to the queue.
    player.moved = { [weak self] in Task { @MainActor in self?.discovery.top() } }
    player.pressed = { [weak self] key in Task { await self?.press(key) } }
    do {
      if let data = UserDefaults.standard.data(forKey: "listeningHistory"),
        let saved = try? JSONDecoder().decode([Track].self, from: data)
      {
        recent = saved
      } else if let data = UserDefaults.standard.data(forKey: "recentVideos"),
        let videos = try? JSONDecoder().decode([Video].self, from: data)
      {
        recent = videos.map(Track.online)
      }
      try FileManager.default.createDirectory(
        at: Track.directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: index.path) {
        tracks = try JSONDecoder().decode([Track].self, from: Data(contentsOf: index))
      }
    } catch { problem = error.localizedDescription }
    readPlays()
    #if targetEnvironment(macCatalyst)
    if let song = resumable { player.show(song, playing: false) }
    active = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.tellMac() } }
    #endif
  }

  private var active: NSObjectProtocol?
  var canPlay: Bool { current != nil || resumable != nil }
  /// What the play key starts when nothing has played yet: the last song, or the first in the library
  private var resumable: Track? {
    guard let last = recent.first else { return tracks.first }
    return tracks.first { $0.id == last.id } ?? (last.video == nil ? tracks.first : last)
  }

  /// The online song that the play button would start
  var startsWith: Video? { current == nil && resumable?.saved != true ? resumable?.video : nil }

  private func press(_ key: MediaKey) async {
    let here = remoteTrack == nil && player.current != nil
    switch key {
    case .play: if here { player.resume() } else if !playing { await toggle() }
    case .pause: if here { player.pause() } else if playing { await toggle() }
    case .toggle: if here { player.toggle() } else { await toggle() }
    case .next: await skip(1)
    case .previous: await skip(-1)
    case .seek(let time): await seek(time)
    }
  }

  func remember(_ item: Track) {
    guard recent.first?.id != item.id else { return }
    recent = [item] + recent.filter { $0.id != item.id }.prefix(29)
    if let data = try? JSONEncoder().encode(recent) {
      UserDefaults.standard.set(data, forKey: "listeningHistory")
    }
  }

  func forgetHistory() {
    recent = []
    UserDefaults.standard.removeObject(forKey: "listeningHistory")
    UserDefaults.standard.removeObject(forKey: "recentVideos")
    plays = []
    keepsPlays = true
    writePlays()
  }

  private func readPlays() {
    if FileManager.default.fileExists(atPath: playsFile.path) {
      do { plays = try JSONDecoder().decode([Play].self, from: Data(contentsOf: playsFile)) } catch {
        // A file that can't be read is left as it is.
        keepsPlays = false
      }
    } else {
      // The first start with a history: the recent songs count as heard.
      plays = Play.start(from: recent, now: Date(), library: Set(tracks.map(\.id)))
      writePlays()
    }
  }

  private func writePlays() {
    guard keepsPlays else { return }
    try? JSONEncoder().encode(plays).write(
      to: playsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  private func heard(_ play: Play) {
    var play = play
    if tracks.contains(where: { $0.id == play.key }) { play.song = nil }
    plays = Array(([play] + plays).prefix(Play.limit))
    writePlays()
  }

  var playbackQueue: [Track] { remoteTrack == nil ? player.queue : queue }
  var currentIndex: Int { remoteTrack == nil ? player.index : (status?.currentIndex ?? 0) }

  func jump(to position: Int) async {
    guard playbackQueue.indices.contains(position) else { return }
    if remoteTrack == nil {
      player.jump(to: position)
    } else {
      await command("select", ["index": position, "revision": status?.revision ?? ""])
    }
  }

  func persist() {
    do { try JSONEncoder().encode(tracks).write(to: index, options: .atomic) } catch {
      problem = error.localizedDescription
    }
  }

  func add(_ urls: [URL]) async {
    guard busy == nil else { return }
    busy = "Importing"
    for (i, url) in urls.enumerated() {
      busy = "Importing \(i+1) of \(urls.count)"
      do {
        let t = try await Track.importFile(url)
        if !tracks.contains(where: { $0.id == t.id }) { tracks.insert(t, at: 0) }
        persist()
      } catch { problem = error.localizedDescription }
    }
    busy = nil
    await refresh()
  }

  func refresh() async {
    guard !checking, busy == nil else { return }
    checking = true
    defer { checking = false }
    do {
      let list = try await api.songs()
      // The home was forgotten while it answered.
      guard Login.load() != nil else { return }
      Task { await playlists.sync() }
      if !online { online = true }
      Task {
        await favourites.flush(self)
        await syncHeartDownloads()
      }
      if notice != nil { notice = nil }
      let server = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      var updated = tracks.compactMap { song -> Track? in
        if var fresh = server[song.id] {
          fresh.original = song.original
          return fresh
        }
        guard song.saved else { return nil }
        var local = song
        local.remote = nil
        return local
      }
      let known = Set(updated.map(\.id))
      updated.insert(contentsOf: list.filter { !known.contains($0.id) }, at: 0)
      if updated != tracks {
        tracks = updated
        persist()
      }
      for item in tracks where item.pending == true {
        guard busy == nil else { return }
        busy = "Sending \(item.title)"
        defer { busy = nil }
        do {
          try await api.upload(item)
          try await Task.sleep(for: .seconds(2))
          if let fresh = try await api.songs().first(where: { $0.id == item.id }),
            let i = tracks.firstIndex(where: { $0.id == item.id })
          {
            tracks[i].remote = fresh.remote
            tracks[i].pending = false
            persist()
          }
        } catch {
          notice = "Upload pending · " + error.localizedDescription
          break
        }
      }
      if busy == nil {
        for song in tracks where favourites.contains(song) && song.remote != nil && !song.saved {
          guard !Task.isCancelled else { return }
          await save(song)
        }
        for song in tracks
        where song.saved && song.remote != nil
          && !FileManager.default.fileExists(atPath: song.sharedLyrics.path)
          && !FileManager.default.fileExists(atPath: song.lyrics.path)
        {
          if Task.isCancelled { break }
          await fetchLyrics(song)
        }
      }
    } catch {
      if Task.isCancelled { return }
      notice = error.localizedDescription
      lostSpeakerContact()
    }
  }

  func fetchLyrics(_ song: Track) async {
    guard !song.id.hasPrefix("nd-"), remoteTrack?.id != song.id else { return }
    if let map = try? await api.cues(song.id) {
      song.cacheMap(map)
      if remoteTrack == nil && song.id == current?.id { readLyrics(song) }
      return
    }
    guard let value = try? await api.words(song.id), !value.isEmpty else { return }
    if !FileManager.default.fileExists(atPath: song.lyrics.path) {
      try? JSONEncoder().encode(value).write(to: song.lyrics, options: .atomic)
    }
    if song.id == current?.id && remoteTrack == nil { readLyrics(song) }
  }

  func readLyrics(_ song: Track) {
    guard remoteTrack == nil else { return }
    untimed = song.cachedText
    if untimed != nil { words = nil; return }
    if let shared = song.cachedSharedWords {
      words = shared
      return
    }
    words = (try? Data(contentsOf: song.lyrics)).flatMap {
      try? JSONDecoder().decode([Word].self, from: $0)
    }
  }

  func save(_ song: Track, quiet: Bool = false) async {
    guard busy == nil, !song.saved else { return }
    busy = "Saving \(song.title)"
    defer { busy = nil }
    do {
      try await api.download(song)
      await fetchLyrics(song)
    } catch { if !quiet { problem = error.localizedDescription } }
  }

  /// A song only this device has, chosen while the home has a queue: the output is here from then on,
  /// so that the queue neither hides nor stops it.
  private func staysHere(_ song: Track?) {
    guard let song, route == .automatic, online, !homeCanPlay(song), !(speakers.snapshot?.queue ?? []).isEmpty
    else { return }
    route = .phone
    detachPlayer()
  }

  /// Episodes have none to look for.
  private func lyrics(for song: Track?, token: UInt64) {
    guard song?.episode == true else { return startAutomaticLyrics(song, token: token) }
    startAutomaticLyrics(nil, token: 0)
    words = nil
    untimed = nil
    lyricFailure = "Episodes have no lyrics"
  }

  func byline(_ song: Track) -> String {
    guard remoteTrack == nil, player.current?.id == song.id else { return song.artist }
    return player.advert ? "Advert on the TV" : player.waiting && player.playing ? "Waiting for YouTube…" : song.artist
  }

  /// A TV and the home server don't both play: this device leaves "home" for the TV.
  func connectTV(_ tv: TVDevice) async {
    guard player.television?.id != tv.id else { return }
    do {
      try await player.connectTV(tv)
      guard player.television?.id == tv.id else { return }
      route = .phone
      detachPlayer()
      player.show(MusicNotice(title: "Connected", detail: "\(tv.name) plays the videos now", icon: "tv"))
    } catch {
      player.show(MusicNotice(title: "Couldn’t reach \(tv.name)", detail: error.localizedDescription, icon: MusicNotice.warning))
    }
  }

  func play(_ song: Track, list: [Track], offset: Double = 0) async {
    if player.television != nil { return player.play(song, in: list) }
    guard !commandBusy else { return }
    commandBusy = true
    defer { commandBusy = false }
    readLyrics(song)
    if useHome, song.remote != nil {
      let position = list.firstIndex(where: { $0.id == song.id }) ?? 0
      let items = Array(list.dropFirst(position).filter { $0.remote != nil }.prefix(100))
      do {
        player.stop()
        let result = try await api.control("set", ["id": items.compactMap(\.remote)])
        follow(result)
        if offset > 0 { try await remoteSeek(offset) }
        if !song.saved { Task { await self.save(song) } }
        return
      } catch {
        problem = error.localizedDescription
        return
      }
    }
    if remoteTrack != nil {
      remoteTrack = nil
      status = nil
    }
    if !song.saved && online { await save(song, quiet: true) }
    guard song.saved else { return await playAway(song, list: list, offset: offset) }
    player.play(song, in: list.filter(\.saved))
    if offset > 0 { player.seek(offset) }
  }

  func playOnline(_ video: Video, results: [Video]) async {
    if useHome && !localHostOnly {
      await playHosted(.online(video))
      return
    }
    if remoteTrack != nil {
      remoteTrack = nil
      status = nil
    }
    let track = Track.online(video)
    player.play(track, in: results.map(Track.online))
  }

  /// Another output, chosen by hand: the music goes along, as with any other speaker.
  func select(_ output: Output) async {
    if output != .phone, remoteTrack == nil, player.current != nil { return await playThere(output) }
    player.leaveTV()
    if output == .phone { return await playHere() }
    await followHome(output)
  }

  /// The home's own queue as it is. This never sends a play, seek, clear or queue replacement.
  func followHome(_ output: Output = .automatic) async {
    player.leaveTV()
    // Back to the home: what plays here stops.
    let back = output == .home || route == .phone
    route = output
    if online {
      if back && player.current != nil { player.stop() }
      // Chosen by hand, so it isn't a home that comes by.
      reached = true
      if let snapshot = speakers.snapshot { receiveSpeakerState(snapshot) }
    }
    do {
      let state = try await api.control("status")
      if back && player.current != nil { player.stop() }
      reached = true
      receiveSpeakerState(state)
    } catch {
      if !Task.isCancelled {
        notice = error.localizedDescription
        lostSpeakerContact()
      }
    }
  }

  func receiveSpeakerState(_ value: Status) {
    let priorHearts = favourites.songs
    do { try favourites.receive(value) } catch { notice = "Could not store shared favourites." }
    if priorHearts != favourites.songs && player.allows("sharedNotices") {
      let added = favourites.songs.first { song in
        !priorHearts.contains(where: { $0.id == song.id })
      }
      let removed = priorHearts.first { song in !favourites.contains(song) }
      if let song = added ?? removed {
        player.show(
          MusicNotice(
            title: added == nil ? "Removed from Favourites" : "New shared favourite",
            detail: song.title, icon: "heart.fill", cover: song))
      }
    }
    guard !value.precedes(speakers.snapshot) else { return }
    if let old = speakers.snapshot, let saved = value.saved, let previous = old.saved,
      saved.count > previous.count && player.allows("offlineNotices")
    {
      let key = saved.first { !previous.contains($0) }
      let track = favourites.songs.first { $0.video?.id == key }
      player.show(
        MusicNotice(
          title: "Saved on server", detail: track?.title ?? "Available offline", icon: "arrow.down",
          cover: track))
    }
    if let old = speakers.snapshot, old.revision != value.revision, let before = old.tracks,
      let after = value.tracks,
      after.count > before.count && !speakers.busy && !commandBusy
        && player.allows("sharedNotices"),
      let song = after.last, after.starts(with: before)
    {
      player.show(
        MusicNotice(
          title: "Added to shared queue", detail: song.title, icon: "music.note.list", cover: song))
    }
    lastSpeakerContact = ProcessInfo.processInfo.systemUptime
    let arrived = !reached
    reached = true
    if !online { online = true }
    if route == .phone {
      speakers.snapshot = value
      return
    }
    // A home that comes into reach never takes away a song that plays here.
    if arrived && player.current != nil && player.playing {
      route = .phone
      speakers.snapshot = value
      if remoteTrack != nil { detachPlayer() }
      player.show(
        MusicNotice(
          title: "\(homeName) is here", detail: "Your music stays here", icon: "hifispeaker.2.fill",
          action: "Play there", run: { Task { await self.playThere() } }))
      return
    }
    // A song only this device has goes on here, whatever the home plays.
    if let mine = player.current, !homeCanPlay(mine), player.playing || !value.playing {
      if remoteTrack != nil { detachPlayer() }
      speakers.snapshot = value
      return
    }
    if !(value.queue ?? []).isEmpty && player.current != nil { player.stop() }
    apply(value)
  }

  func follow(_ value: Status) {
    let newest = value.precedes(speakers.snapshot) ? speakers.snapshot ?? value : value
    receiveSpeakerState(newest)
  }

  private func apply(_ value: Status) {
    if value.issue != nil && value.issue != status?.issue { notice = value.issue }
    if speakers.snapshot != value { speakers.snapshot = value }
    if value.queue != nil {
      let fresh = speakers.items(self)
      if fresh != queue {
        objectWillChange.send()
        queue = fresh
      }
      if queue.isEmpty {
        detachPlayer()
        return
      }
    }
    if status?.playing != value.playing || status?.gain != value.gain
      || status?.loading != value.loading || status?.currentIndex != value.currentIndex
      || status?.sequence != value.sequence
    {
      objectWillChange.send()
    }
    status = value
    Task { @MainActor in discovery.top() }
    if queue.indices.contains(value.currentIndex) {
      let song = queue[value.currentIndex]
      if remoteTrack?.id != song.id {
        remoteTrack = song
        cueTask?.cancel()
        cueKey = song.id
        readingCues = false
        usingSharedCues = false
        sharedCueVersion = -1
        remoteLyrics(song)
      } else if remoteTrack != song {
        remoteTrack = song
      }
    }
    updateCues(value.cueVersion ?? 0)
    #if targetEnvironment(macCatalyst)
    tellMac()
    #endif
  }

  #if targetEnvironment(macCatalyst)
  private var keysHere = false
  /// Music at home takes the Mac's media keys only when the app is in front or it was asked for here. A
  /// song someone else starts leaves them with the video you are watching.
  private func tellMac() {
    guard let song = remoteTrack, let status else { return }
    let before = keysHere
    if UIApplication.shared.applicationState == .active || ProcessInfo.processInfo.systemUptime - asked < 4 {
      keysHere = true
    } else if !status.playing {
      keysHere = false
    }
    if before || keysHere { player.show(song, playing: status.playing, elapsed: status.elapsed) }
  }
  #endif

  func toggle() async {
    if let song = current, song.video == nil, !playing, useHome != (remoteTrack != nil) {
      await play(tracks.first(where: { $0.id == song.id }) ?? song, list: tracks, offset: elapsed)
    } else if remoteTrack != nil {
      await command(playing ? "stop" : "start")
    } else if current == nil, let song = resumable {
      await play(song, list: song.video == nil ? tracks : recent.filter { $0.video != nil })
    } else {
      player.toggle()
    }
  }

  private func remoteSeek(_ time: Double) async throws {
    receiveSpeakerState(
      try await api.control(
        "skip", ["index": max(0, status?.currentIndex ?? 0), "offset": Int(time)]))
  }

  func seek(_ time: Double) async {
    defer { objectWillChange.send() }
    if remoteTrack == nil {
      player.seek(time)
    } else {
      await command("skip", ["index": max(0, status?.currentIndex ?? 0), "offset": Int(time)])
    }
  }

  func skip(_ delta: Int) async {
    if delta>0,playing,!buffering,elapsed>1,elapsed<25,let track=current {
      DiscoveryTaste.learn(track,.skip)
      dislikes.skipped(track)
    }
    if remoteTrack == nil {
      if delta < 0 { player.previous() } else { player.next() }
    } else if !queue.isEmpty {
      await command(delta < 0 ? "previous" : "next")
    }
  }

  func command(_ action: String, _ args: [String: Any] = [:]) async {
    guard !commandBusy else { return }
    commandBusy = true
    defer { commandBusy = false }
    speakers.revision += 1
    var params = args
    if action == "skip" {
      params["revision"] = status?.revision
      params["expected"] = currentIndex
    }
    do { receiveSpeakerState(try await api.control(action, params)) } catch {
      problem = error.localizedDescription
    }
  }
}
