import AVFoundation
import MediaPlayer
import SwiftUI

enum MediaKey { case play, pause, toggle, next, previous, seek(Double) }

@MainActor
final class Player: ObservableObject {
  /// What a media key does, wherever the music plays
  var pressed: ((MediaKey) -> Void)?
  @Published var current: Track?
  @Published var playing = false
  var elapsed = 0.0
  @Published var duration = 0.0
  @Published var error: String?
  @Published var buffering = false
  /// Why the last song stopped. Said by the big player when it is open, by a notice otherwise.
  @Published var streamError: String?
  /// The big player is open
  var covered = false
  /// A song has waited long for its first sound
  @Published private(set) var waiting = false
  private var waitingTask: Task<Void, Never>?
  /// Songs YouTube refused one after another
  private var refused = 0
  /// The song that is being tried again, and how often it was
  private var retried = ""
  private var tries = 0
  /// The song the person picked. It isn't swapped for the next one when it doesn't play.
  private var chosen = ""
  /// Recordings that YouTube refused for the song that is wanted
  private var turnedDown: [String] = []
  /// The recording that takes its place
  private var swapping = ""
  private var asked = ""
  private var lastSecond = 0
  private var askedAt = 0.0
  private var readyAt: Double?
  /// Where the song goes on once it can
  private var resumeAt: Double?
  private(set) var lastNoted = 0.0
  private let places = EpisodePlaces()
  /// The queue was replaced, or a song of it changed. Discover listens.
  var replaced: (() -> Void)?
  var moved: (() -> Void)?
  /// A song ended or was left after it had been heard
  var played: ((Play) -> Void)?
  private var ear = Ear()
  /// The queue ran to its end with nothing to follow
  private var ranOut = false

  // A TV plays the video in its own YouTube app and this is its remote control. See TVRemote.swift.
  @Published var television: TVDevice?
  @Published var reaching: String?
  @Published var tvVolume = 0.5
  @Published var advert = false
  var session: TVSession?
  /// Which connection is the current one. Another's late words are ignored.
  var tvTurn = UUID()
  /// The video the TV was last asked for, until it says it has it
  var tvWant: String?
  var tvEnd: Task<Void, Never>?
  /// Where the TV was asked to start, until it has said where it is
  var tvFrom: Double?
  /// A song that came back from the TV waits here, paused at this second
  var held: Double?

  let stream = OnlineAudio()
  var trackChanged: ((Track?, UInt64) -> Void)?
  @Published var lyricLatency = 0.0
  @Published var outputKind = "phone"
  var lastProgress = ProcessInfo.processInfo.systemUptime
  private var lyricCorrection = 0.0
  var lyricPosition: Double {
    if television != nil { return position }
    guard isOnline && playing && !buffering else { return elapsed }
    let age = max(0, ProcessInfo.processInfo.systemUptime - lastProgress)
    return position + lyricCorrection * max(0, 1 - age / 0.35)
  }
  private var lastPublished = -1
  private var loadingTask = UIBackgroundTaskIdentifier.invalid
  private var waitingForPlay = false
  /// Playing, or about to: a song from the net says "not yet" for a moment while it starts
  var wantsToPlay: Bool { playing || (isOnline && waitingForPlay && !ranOut) }
  private var resumeAfterInterruption = false
  private var observers: [NSObjectProtocol] = []
  private var isOnline = false
  var position: Double {
    guard isOnline else {
      let seconds = audio.currentTime().seconds
      return seconds.isFinite ? max(seconds, 0) : elapsed
    }
    guard playing, !buffering else { return elapsed }
    let age = max(0, ProcessInfo.processInfo.systemUptime - lastProgress)
    // A TV says where it is now and then; the song runs on in between, but not under an advert.
    if television != nil { return advert ? elapsed : min(duration > 0 ? duration : .infinity, elapsed + age) }
    return elapsed + min(0.35, age)
  }
  let audio = AVPlayer()
  @Published var queue: [Track] = [] { didSet { moved?() } }
  @Published var repeatMode: RepeatMode = .off
  @Published var sleepMode: SleepMode = .off
  @Published var practiceLine: Range<Double>?
  @Published var musicNotice: MusicNotice?
  var sleepTask: Task<Void, Never>?
  var practiceTask: Task<Void, Never>?
  var noticeTask: Task<Void, Never>?
  var index = 0
  private var clock: Any?
  private var status: NSKeyValueObservation?
  private var state: NSKeyValueObservation?
  private var end: NSObjectProtocol?
  private var failed: NSObjectProtocol?
  private var info: [String: Any] = [:]
  private var metadataTask: Task<Void, Never>?

  init() {
    audio.actionAtItemEnd = .pause
    clock = audio.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.08, preferredTimescale: 600), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated {
        guard let self, !self.isOnline, time.seconds.isFinite else { return }
        self.elapsed = max(0, time.seconds)
        self.listen()
        if Int(self.elapsed) != self.lastSecond {
          self.lastSecond = Int(self.elapsed)
          self.ahead()
        }
        if let seconds = self.audio.currentItem?.duration.seconds, seconds.isFinite, seconds > 0,
          self.duration != seconds
        {
          self.duration = seconds
          self.publish()
        }
      }
    }
    state = audio.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
      Task { @MainActor in
        guard let self, !self.isOnline else { return }
        self.playing = self.audio.timeControlStatus != .paused
        self.publish()
      }
    }
    let notifications = NotificationCenter.default
    observers.append(
      notifications.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] notification in
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        MainActor.assumeIsolated {
          guard let self, self.television == nil else { return }
          if type == AVAudioSession.InterruptionType.began.rawValue {
            self.resumeAfterInterruption = self.playing
            self.pause()
          } else if self.resumeAfterInterruption
            && AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
          {
            self.resumeAfterInterruption = false
            self.resume()
          }
        }
      })
    observers.append(
      notifications.addObserver(
        forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
      ) { [weak self] note in
        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        MainActor.assumeIsolated {
          self?.updateOutput()
          if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue && self?.television == nil {
            self?.pause()
          }
        }
      })
    // The keyboard's media keys, headphones and Control Center
    let center = MPRemoteCommandCenter.shared()
    for (command, key) in [
      (center.togglePlayPauseCommand, MediaKey.toggle), (center.playCommand, .play),
      (center.pauseCommand, .pause), (center.nextTrackCommand, .next), (center.previousTrackCommand, .previous),
    ] {
      command.addTarget { [weak self] _ in
        Task { @MainActor in self?.pressed?(key) }
        return .success
      }
    }
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
        return .commandFailed
      }
      Task { @MainActor in self?.pressed?(.seek(position)) }
      return .success
    }
  }

  func play(_ song: Track, in list: [Track], from: Double? = nil) {
    var list = list
    if television != nil {
      guard song.video != nil else { return refuseFile() }
      list = list.filter { $0.video != nil }
    }
    refused = 0
    replaced?()
    queue = list
    index = list.firstIndex(of: song) ?? 0
    chosen = song.id
    load(from: from)
  }

  /// Disliked songs go, and the one that plays gives way to the next.
  func leaveOut(_ goes: (Track) -> Bool) {
    guard current != nil, queue.indices.contains(index) else { return }
    let now = queue[index]
    let later = queue[(index + 1)...].filter { !goes($0) }
    if !goes(now) {
      if later.count != queue.count - index - 1 { queue = Array(queue[...index]) + later }
      return
    }
    queue = Array(queue[..<index]) + later
    if later.isEmpty { return stop() }
    load()
  }

  /// A song put here without playing: play starts it at that second.
  func wait(_ song: Track, in list: [Track], at: Double) {
    stop()
    queue = list
    index = list.firstIndex(of: song) ?? 0
    isOnline = true
    begin(song)
    duration = song.seconds
    elapsed = at
    held = at
    trackChanged?(song, 0)
    publish()
  }

  /// Songs found while the queue was running out. Plays on if it had already ended.
  func append(_ songs: [Track]) {
    let over = ranOut && !playing && current != nil && index == queue.count - 1
    queue += songs
    if television != nil { for id in songs.compactMap({ $0.video?.id }) { tell(session?.add(id)) } }
    if over && !songs.isEmpty { next() }
  }

  func next() {
    guard !queue.isEmpty else { return }
    index = (index + 1) % queue.count
    load()
  }

  func previous() {
    guard !queue.isEmpty else { return }
    if elapsed > 4 {
      seek(0)
      return
    }
    index = (index + queue.count - 1) % queue.count
    load()
  }

  func toggle() {
    if playing { pause() } else { resume() }
  }

  func pause() {
    noteEpisode()
    if television != nil {
      elapsed = position
      playing = false
      tell(session?.pause())
      publish()
    } else if isOnline {
      waitingForPlay = false
      elapsed = position
      playing = false
      stream.pause()
      publish()
    } else {
      audio.pause()
    }
  }

  private func finishLoading() {
    if loadingTask != .invalid {
      UIApplication.shared.endBackgroundTask(loadingTask)
      loadingTask = .invalid
    }
  }

  func updateOutput() {
    guard television == nil else {
      outputKind = "tv"
      lyricLatency = 0
      return
    }
    // MSE subtracts the AudioQueue buffers, but audio can still be in transit to the output.
    let session = AVAudioSession.sharedInstance()
    let port = session.currentRoute.outputs.first?.portType
    outputKind = port?.rawValue ?? "phone"
    switch port {
    case .airPlay, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
      lyricLatency = max(0, session.outputLatency)
    default:
      lyricLatency = 0
    }
  }

  private func activateAudio() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try session.setActive(true)
    updateOutput()
  }

  func listen() {
    ear.hear(elapsed, of: duration, playing: playing && !buffering && !advert, time: ProcessInfo.processInfo.systemUptime)
  }

  private func leaveSong() {
    if let play = ear.finish(at: Date()) { played?(play) }
  }

  func stop() {
    leaveSong()
    ear = Ear()
    noteEpisode()
    if television != nil { tell(session?.pause()) }
    tvEnd?.cancel()
    tvWant = nil
    held = nil
    resumeAt = nil
    advert = false
    wait(false)
    replaced?()
    practice(nil)
    setSleep(.off)
    noticeTask?.cancel()
    musicNotice = nil
    finishLoading()
    stream.stop()
    buffering = false
    streamError = nil
    playing = false
    audio.pause()
    metadataTask?.cancel()
    audio.replaceCurrentItem(with: nil)
    isOnline = false
    current = nil
    trackChanged?(nil, 0)
    queue = []
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    #if targetEnvironment(macCatalyst)
    MPNowPlayingInfoCenter.default().playbackState = .stopped
    #endif
  }

  func resume() {
    guard current != nil else { return }
    ranOut = false
    if let at = held { return load(from: at) }
    if television != nil {
      if streamError != nil || (duration > 0 && elapsed >= duration - 0.1) { return load() }
      playing = true
      lastProgress = ProcessInfo.processInfo.systemUptime
      tell(session?.resume())
      publish()
      return
    }
    if isOnline {
      if streamError != nil || (duration > 0 && elapsed >= duration - 0.1) {
        load()
        return
      }
      do {
        try activateAudio()
        waitingForPlay = true
        stream.play()
        playing = true
        lastProgress = ProcessInfo.processInfo.systemUptime
        publish()
      } catch { fail(error.localizedDescription) }
      return
    }
    if audio.currentItem?.status == .failed {
      load()
      return
    }
    do {
      try activateAudio()
      if duration > 0 && elapsed >= duration - 0.1 { seek(0) }
      audio.play()
    } catch { self.error = error.localizedDescription }
  }

  func seek(_ seconds: Double) {
    if let practiceLine, !practiceLine.contains(seconds) { practice(nil) }
    objectWillChange.send()
    lyricCorrection = 0
    elapsed = seconds
    if held != nil {
      held = seconds
    } else if television != nil {
      lastProgress = ProcessInfo.processInfo.systemUptime
      tell(session?.seek(seconds))
    } else if isOnline {
      lastProgress = ProcessInfo.processInfo.systemUptime
      stream.seek(seconds)
    } else {
      audio.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }
    publish()
  }

  /// `from`: where to start, for a song that goes on where it was left.
  func load(from: Double? = nil) {
    guard queue.indices.contains(index) else { return }
    noteEpisode()
    held = nil
    ranOut = false
    readyAt = nil
    let song = queue[index]
    if retried != song.id {
      retried = song.id
      tries = 0
      if swapping != song.id { turnedDown = [] }
    }
    resumeAt = from ?? (song.video?.podcast == true ? places.place(song.video!.id) : nil)
    practice(nil)
    if sleepMode == .afterSong && current?.id != song.id { setSleep(.off) }
    finishLoading()
    if isOnline { stream.stop() }
    metadataTask?.cancel()
    streamError = nil
    buffering = false
    lyricCorrection = 0
    lastPublished = -1
    isOnline = song.video != nil && (television != nil || !song.travelCopy)
    begin(song)
    wait(isOnline)
    moved?()
    if television != nil, let video = song.video {
      cast(song, video: video)
      return
    }
    if isOnline, let video = song.video {
      audio.pause()
      audio.replaceCurrentItem(with: nil)
      playStream(song, video: video)
      return
    }
    trackChanged?(song, 0)
    let item = AVPlayerItem(url: song.playbackURL)
    if let end { NotificationCenter.default.removeObserver(end) }
    if let failed { NotificationCenter.default.removeObserver(failed) }
    end = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.audio.currentItem == item else { return }
        self.finishedSong()
      }
    }
    failed = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.error = "Playback stopped. Check your connection and try again." }
    }
    status = item.observe(\.status, options: [.new]) { [weak self] item, _ in
      Task { @MainActor in
        guard let self, self.audio.currentItem == item, item.status == .failed else { return }
        self.audio.pause()
        self.error = item.error?.localizedDescription ?? "This track could not be played."
      }
    }
    audio.replaceCurrentItem(with: item)
    if Singer.shared.possible && !song.episode {
      Task { if let mix = await SongTap.mix(song.playbackURL), audio.currentItem == item { item.audioMix = mix } }
    }
    if let at = resumeAt {
      resumeAt = nil
      seek(at)
    }
    publish()
    resume()
  }

  private func begin(_ song: Track) {
    if ear.song?.id != song.id {
      leaveSong()
      ear.start(song)
    }
    current = song
    elapsed = 0
    duration = 0
    info = [MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist]
    publishArtwork(song)
  }

  /// The TV went on by itself to a song further down.
  func follow(_ position: Int) {
    index = position
    let song = queue[position]
    begin(song)
    duration = song.seconds
    lastProgress = ProcessInfo.processInfo.systemUptime
    trackChanged?(song, 0)
    moved?()
    publish()
  }

  private func wait(_ on: Bool) {
    waitingTask?.cancel()
    if waiting { waiting = false }
    guard on else { return }
    waitingTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      guard let self, self.buffering, self.playing else { return }
      self.waiting = true
    }
  }
  /// Where the song about to play goes on, told once.
  func resumeFromHere() -> Double {
    defer { resumeAt = nil }
    return resumeAt ?? 0
  }
  func heardFromTV(loading: Bool) {
    if !loading { wait(false) }
  }

  /// Remembers where an episode is, once it has been heard.
  func noteEpisode(done: Bool = false) {
    guard let video = current?.video, video.podcast == true else { return }
    if done {
      places.forget(video.id)
    } else if held == nil && (television != nil ? !buffering && tvWant == nil : readyAt != nil) {
      lastNoted = ProcessInfo.processInfo.systemUptime
      places.note(video.id, at: position, of: duration)
    }
  }

  /// The two songs after this one that come from the net
  private var upcoming: [Video] {
    if repeatMode == .song || queue.count < 2 { return [] }
    return (1...2).compactMap { step -> Video? in
      let i = index + step
      let song = queue.indices.contains(i) ? queue[i] : repeatMode == .queue ? queue[i % queue.count] : nil
      guard let song, let video = song.video, song.id != current?.id, !song.travelCopy else { return nil }
      return video
    }
  }

  /// Asks for the next two songs 4 s into this one, and again near its end if the answers have gone stale.
  private func ahead() {
    let now = ProcessInfo.processInfo.systemUptime
    guard television == nil, playing, !buffering, let current,
      isOnline ? readyAt.map({ now - $0 >= 4 }) == true : elapsed >= 4
    else { return }
    let next = upcoming
    guard !next.isEmpty else { return }
    let pair = current.id + ">" + next.map(\.id).joined(separator: ">")
    let stale = duration > 0 && duration - elapsed <= 50 && now - askedAt > 150
    guard pair != asked || stale else { return }
    asked = pair
    askedAt = now
    for video in next { OnlineAudio.next(video.id) }
  }

  private func fail(_ text: String) {
    wait(false)
    streamError = text
    if !covered { show(MusicNotice(title: "Playback stopped", detail: text, icon: MusicNotice.warning)) }
  }

  /// The engine couldn't play it: tried again, then looked for elsewhere, before anyone hears of it.
  private func refuse(_ code: String?, _ message: String?, wanted: Bool) {
    guard let song = current else { return }
    let trouble = PlayTrouble(song: song.title, code: code, message: message)
    let at = elapsed > 1 ? elapsed : nil
    if !wanted && trouble.hiccup {
      // Paused before it had come: it is asked for again with play, and nothing went wrong.
      held = at ?? 0
      return publish()
    }
    guard wanted, trouble.hiccup || trouble.goesOn else { return giveUp(song, trouble) }
    // A bad moment passes: a lost connection is worth three more tries, a refusal one.
    if tries < (trouble.hiccup ? 3 : 1) {
      tries += 1
      return after([0, 1.5, 5][min(tries - 1, 2)], song) { $0.load(from: at) }
    }
    // The same recording, put up by someone else
    guard trouble.goesOn, let video = song.video, video.podcast != true, turnedDown.count < 3 else {
      return giveUp(song, trouble)
    }
    turnedDown.append(video.id)
    let refused = turnedDown
    hold()
    Task {
      let found = (try? await Catalog.find(StandIn.query(song))) ?? []
      guard current?.id == song.id, playing, queue.indices.contains(index), queue[index].id == song.id else { return }
      guard let other = StandIn.pick(song, from: found.filter { !refused.contains($0.id) }) else {
        return giveUp(song, trouble)
      }
      let track = Track.online(other)
      if chosen == song.id { chosen = track.id }
      swapping = track.id
      queue[index] = track
      load(from: at)
    }
  }

  /// The song is still wanted while something is tried for it.
  private func hold() {
    playing = true
    buffering = true
    waitingForPlay = true
    wait(true)
    publish()
  }
  private func after(_ seconds: Double, _ song: Track, _ next: @escaping (Player) -> Void) {
    if seconds == 0 { return next(self) }
    hold()
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard let self, current?.id == song.id, playing, buffering else { return }
      next(self)
    }
  }

  /// Nothing helped. A song whose turn came by itself lets the next one play, a chosen one says so and stays.
  private func giveUp(_ song: Track, _ trouble: PlayTrouble) {
    wait(false)
    playing = false
    buffering = false
    var notice = MusicNotice(title: trouble.title, detail: trouble.detail, icon: MusicNotice.warning)
    let more = queue.indices.contains(index + 1) || (repeatMode == .queue && queue.count > 1)
    if trouble.goesOn && more && refused < 5 && sleepMode != .afterSong && chosen != song.id {
      refused += 1
      next()
      show(notice)
    } else {
      streamError = trouble.title + ". " + trouble.detail
      if more {
        notice.action = "Next song"
        notice.run = { [weak self] in self?.next() }
      }
      if !covered { show(notice) }
      publish()
    }
  }

  func finishedSong() {
    if let track=current, duration>40, elapsed>duration*0.8 { DiscoveryTaste.learn(track,.finish) }
    noteEpisode(done: true)
    listen()
    leaveSong()
    if sleepMode == .afterSong {
      setSleep(.off)
    } else if let region = practiceLine {
      seek(region.lowerBound)
      resume()
      return
    } else if repeatMode == .song {
      load()
      return
    } else if index + 1 < queue.count || repeatMode == .queue {
      next()
      return
    } else {
      ranOut = true
    }
    pause()
    if !isOnline { seek(0) }
    publish()
  }

  private func publishArtwork(_ song: Track) {
    metadataTask = Task {
      guard let cover = await song.image(), !Task.isCancelled, current?.id == song.id else {
        return
      }
      info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { _ in cover }
      publish()
    }
  }

  func jump(to position: Int) {
    guard queue.indices.contains(position) else { return }
    index = position
    chosen = queue[position].id
    load()
  }

  private func playStream(_ song: Track, video: Video) {
    duration = video.seconds
    do { try activateAudio() } catch {
      playing = false
      fail(error.localizedDescription)
      return
    }
    loadingTask = UIApplication.shared.beginBackgroundTask(withName: "Load song") { [weak self] in
      Task { @MainActor in self?.finishLoading() }
    }
    waitingForPlay = true
    buffering = true
    playing = true
    if let resumeAt { elapsed = resumeAt }
    publish()
    stream.load(video) { [weak self] event in
      guard let self, self.current?.id == song.id else { return }
      self.applyStreamEvent(event)
    }
    trackChanged?(song, stream.generation)
  }

  private func applyStreamEvent(_ event: EngineEvent) {
    if let ms = event.duration, ms > 0, duration != ms / 1000 { duration = ms / 1000 }
    if let ms = event.position, ms >= 0, resumeAt == nil {
      // Ease small delivery jitter between progress events. A seek or track change jumps immediately.
      let drift = lyricPosition - ms / 1000
      lyricCorrection = abs(drift) < 0.2 && !buffering && playing ? drift : 0
      elapsed = ms / 1000
      lastProgress = ProcessInfo.processInfo.systemUptime
    }
    switch event.state {
    case "ready":
      updateOutput()
      finishLoading()
      buffering = false
      playing = waitingForPlay && (event.playing ?? true)
      wait(false)
      refused = 0
      if readyAt == nil { readyAt = ProcessInfo.processInfo.systemUptime }
      if let at = resumeAt {
        resumeAt = nil
        seek(at)
      }
    case "buffering":
      lyricCorrection = 0
      buffering = true
      playing = waitingForPlay
    case "error":
      let wanted = playing
      finishLoading()
      wait(false)
      playing = false
      buffering = false
      stream.stop()
      refuse(event.code, event.message, wanted: wanted)
    case "ended":
      finishLoading()
      playing = false
      buffering = false
      elapsed = duration
      finishedSong()
      return
    default: break
    }
    listen()
    #if DEBUG
      PlaybackCheck.event(event, player: self)
    #endif
    let second = Int(elapsed)
    if event.state != nil || second != lastPublished {
      lastPublished = second
      ahead()
      if ProcessInfo.processInfo.systemUptime - lastNoted > 10 { noteEpisode() }
      publish()
    }
  }

  func publish() {
    guard current != nil else { return }
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
    info[MPNowPlayingInfoPropertyPlaybackRate] =
      isOnline ? (playing && !buffering && !advert ? Float(1) : Float(0)) : audio.rate
    if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    #if targetEnvironment(macCatalyst)
    // The Mac gives its media keys to the app that says it is playing
    MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    shown = nil
    #endif
  }

  #if targetEnvironment(macCatalyst)
  private var shown: String?
  /// Tells the Mac about a song that doesn't play here: one at home, or the one the play key would start.
  func show(_ song: Track, playing: Bool, elapsed: Double = 0) {
    guard current == nil else { return }
    if shown != song.id {
      shown = song.id
      info = [MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist]
      metadataTask?.cancel()
      metadataTask = Task {
        guard let cover = await song.image(), !Task.isCancelled, shown == song.id else { return }
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { _ in cover }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
      }
    }
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
    info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? Float(1) : Float(0)
    if song.seconds > 0 { info[MPMediaItemPropertyPlaybackDuration] = song.seconds }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
  }
  #endif
}
