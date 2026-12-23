import AVFoundation
import MediaPlayer
import SwiftUI

enum MediaKey { case play, pause, toggle, next, previous, seek(Double) }

@MainActor
final class Player: ObservableObject {
  /// What a media key does, wherever the music plays
  var pressed: ((MediaKey) -> Void)?
  @Published private(set) var current: Track?
  @Published private(set) var playing = false
  private(set) var elapsed = 0.0
  @Published private(set) var duration = 0.0
  @Published var error: String?
  @Published private(set) var buffering = false
  @Published private(set) var streamError: String?
  private let stream = OnlineAudio()
  var trackChanged: ((Track?, UInt64) -> Void)?
  @Published private(set) var lyricLatency = 0.0
  @Published private(set) var outputKind = "phone"
  private var lastProgress = ProcessInfo.processInfo.systemUptime
  private var lyricCorrection = 0.0
  var lyricPosition: Double {
    guard isOnline && playing && !buffering else { return elapsed }
    let age = max(0, ProcessInfo.processInfo.systemUptime - lastProgress)
    return position + lyricCorrection * max(0, 1 - age / 0.35)
  }
  private var lastPublished = -1
  private var loadingTask = UIBackgroundTaskIdentifier.invalid
  private var waitingForPlay = false
  private var resumeAfterInterruption = false
  private var observers: [NSObjectProtocol] = []
  private var isOnline = false
  var position: Double {
    guard isOnline else {
      let seconds = audio.currentTime().seconds
      return seconds.isFinite ? max(seconds, 0) : elapsed
    }
    guard playing, !buffering else { return elapsed }
    return elapsed + min(0.35, max(0, ProcessInfo.processInfo.systemUptime - lastProgress))
  }
  private let audio = AVPlayer()
  @Published var queue: [Track] = []
  @Published var repeatMode: RepeatMode = .off
  @Published var sleepMode: SleepMode = .off
  @Published var practiceLine: Range<Double>?
  @Published var musicNotice: MusicNotice?
  var sleepTask: Task<Void, Never>?
  var practiceTask: Task<Void, Never>?
  var noticeTask: Task<Void, Never>?
  private(set) var index = 0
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
          guard let self else { return }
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
          if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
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

  func play(_ song: Track, in list: [Track]) {
    queue = list
    index = list.firstIndex(of: song) ?? 0
    load()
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
    if isOnline {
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

  private func updateOutput() {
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

  func stop() {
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
      } catch { streamError = error.localizedDescription }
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
    if isOnline {
      lastProgress = ProcessInfo.processInfo.systemUptime
      stream.seek(seconds)
    } else {
      audio.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }
    publish()
  }

  private func load() {
    guard queue.indices.contains(index) else { return }
    let song = queue[index]
    practice(nil)
    if sleepMode == .afterSong && current?.id != song.id { setSleep(.off) }
    finishLoading()
    if isOnline { stream.stop() }
    metadataTask?.cancel()
    streamError = nil
    buffering = false
    lyricCorrection = 0
    lastPublished = -1
    isOnline = song.video != nil && !song.travelCopy
    current = song
    elapsed = 0
    duration = 0
    info = [MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist]
    publishArtwork(song)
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
    publish()
    resume()
  }

  private func finishedSong() {
    if let track=current, duration>40, elapsed>duration*0.8 { DiscoveryTaste.learn(track,.finish) }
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
    load()
  }

  private func playStream(_ song: Track, video: Video) {
    duration = video.seconds
    do { try activateAudio() } catch {
      playing = false
      streamError = error.localizedDescription
      return
    }
    loadingTask = UIApplication.shared.beginBackgroundTask(withName: "Load song") { [weak self] in
      Task { @MainActor in self?.finishLoading() }
    }
    waitingForPlay = true
    buffering = true
    playing = true
    publish()
    stream.load(video) { [weak self] event in
      guard let self, self.current?.id == song.id else { return }
      self.applyStreamEvent(event)
    }
    trackChanged?(song, stream.generation)
  }

  private func applyStreamEvent(_ event: EngineEvent) {
    if let ms = event.duration, ms > 0, duration != ms / 1000 { duration = ms / 1000 }
    if let ms = event.position, ms >= 0 {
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
    case "buffering":
      lyricCorrection = 0
      buffering = true
      playing = waitingForPlay
    case "error":
      finishLoading()
      playing = false
      buffering = false
      streamError =
        event.message ?? "This song couldn’t play (\(event.code ?? "YMusic")). Tap play to retry."
      stream.stop()
    case "ended":
      finishLoading()
      playing = false
      buffering = false
      elapsed = duration
      finishedSong()
      return
    default: break
    }
    #if DEBUG
      PlaybackCheck.event(event, player: self)
    #endif
    let second = Int(elapsed)
    if event.state != nil || second != lastPublished {
      lastPublished = second
      publish()
    }
  }

  private func publish() {
    guard current != nil else { return }
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
    info[MPNowPlayingInfoPropertyPlaybackRate] =
      isOnline ? (playing && !buffering ? Float(1) : Float(0)) : audio.rate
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
