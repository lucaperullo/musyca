import AVFoundation
import MediaPlayer
import SwiftUI

/// The player as the remote control of a TV. The queue stays here; the TV gets it and plays on by itself,
/// also while this app is away.
extension Player {
  /// Connects and hands over what plays here, at the same second.
  func connectTV(_ tv: TVDevice) async throws {
    guard reaching == nil else { return }
    reaching = tv.id
    defer { reaching = nil }
    let turn = UUID()
    let link = try await TVSession.connect(tv) { [weak self] event in
      guard let self, self.tvTurn == turn else { return }
      self.hear(event)
    }
    tvTurn = turn
    // Another TV was playing
    if let old = session {
      if playing { old.pause() }
      old.close()
    }
    tvEnd?.cancel()
    tvWant = nil
    advert = false
    let at = held ?? position, song = current, was = playing
    if song?.video != nil {
      noteEpisode()
      practice(nil)
      stream.stop()
      audio.pause()
      audio.replaceCurrentItem(with: nil)
    } else if song != nil {
      // A file plays only here.
      stop()
    }
    session = link
    television = tv
    updateOutput()
    if let song, song.video != nil {
      let ahead = queue.prefix(index).filter { $0.video != nil }.count
      queue = queue.filter { $0.video != nil }
      index = min(ahead, max(0, queue.count - 1))
      if was {
        load(from: at)
      } else {
        held = at
        elapsed = at
        buffering = false
        publish()
      }
    }
    if song == nil || !was { heardFromTV(loading: false) }
    link.catchUp()
  }

  /// The TV is paused and left. The song waits here, at that second.
  func leaveTV(lost: Bool = false) {
    guard let tv = television, let link = session else { return }
    let at = held ?? position
    noteEpisode()
    tvTurn = UUID()
    tvEnd?.cancel()
    tvWant = nil
    if !lost {
      link.pause()
      link.close()
    }
    session = nil
    television = nil
    advert = false
    playing = false
    buffering = false
    heardFromTV(loading: false)
    elapsed = at
    held = current == nil ? nil : at
    updateOutput()
    publish()
    if lost {
      show(MusicNotice(title: "\(tv.name) is gone", detail: "The song waits here where it was.", icon: MusicNotice.warning))
    }
  }

  /// The app is back after being away.
  func wakeTV() { session?.wake() }

  func setTVVolume(_ level: Double, done: Bool) {
    tvVolume = level
    if done { tell(session?.volume(level * 100)) }
  }

  /// Says so when the TV didn't take a command.
  func tell(_ command: Task<Void, Error>?) {
    guard let command, let tv = television else { return }
    Task {
      do { try await command.value } catch {
        guard television?.id == tv.id else { return }
        show(MusicNotice(title: "\(tv.name) didn’t do that", detail: error.localizedDescription, icon: MusicNotice.warning))
      }
    }
  }

  func refuseFile() {
    show(MusicNotice(title: "Your own files play only here", icon: MusicNotice.warning))
  }

  /// The queue goes to the TV, at the song to play.
  func cast(_ song: Track, video: Video) {
    let at = resumeFromHere()
    let ids = queue.compactMap { $0.video?.id }
    let position = queue.prefix(index).filter { $0.video != nil }.count
    tvEnd?.cancel()
    tvWant = video.id
    advert = false
    duration = video.seconds
    elapsed = at
    lastProgress = ProcessInfo.processInfo.systemUptime
    buffering = true
    playing = true
    publish()
    tell(session?.play(ids, index: position, seconds: at))
    tvFrom = at
    trackChanged?(song, 0)
    let turn = tvTurn
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(12))
      guard let self, self.tvTurn == turn, self.tvWant == video.id, let tv = self.television else { return }
      self.tvWant = nil
      if self.buffering {
        self.show(MusicNotice(title: "\(tv.name) hasn’t started the video", icon: MusicNotice.warning))
      }
    }
  }

  private func hear(_ event: TVEvent) {
    guard television != nil else { return }
    if event.gone { return leaveTV(lost: true) }
    if let volume = event.volume { tvVolume = volume / 100 }
    // Late words about the song before the one just asked for
    if let video = event.video, let tvWant, video != tvWant { return }
    if event.video != nil { tvWant = nil }
    guard let song = current, held == nil, tvWant == nil else { return }
    if let video = event.video, video != song.video?.id {
      // It went on by itself. What comes next here may have changed since it got its list.
      let ending = tvEnd != nil
      tvEnd?.cancel()
      tvEnd = nil
      let after = queue.indices.contains(index + 1) ? queue[index + 1] : nil
      let quiet = sleepMode == .afterSong
      if quiet || repeatMode == .song || (after != nil && after?.video?.id != video) {
        finishedSong()
        if quiet { tell(session?.pause()) }
        return
      }
      guard let next = queue.indices.first(where: { $0 > index && queue[$0].video?.id == video }) else {
        // Past the last song the TV picks its own: the music ends here. Otherwise someone chose it there.
        if ending {
          finishedSong()
          if !playing { tell(session?.pause()) }
        }
        return
      }
      if duration > 40 { DiscoveryTaste.learn(song, .finish) }
      noteEpisode(done: true)
      follow(next)
      elapsed = 0
    }
    // Where it stands now, before anything about playing changes.
    let now = position
    // Before and after an advert the TV still tells the advert's length and time.
    let whole = current?.seconds ?? 0
    let other = event.duration.map { whole > 0 ? abs($0 - whole) > max(5, whole * 0.03) : $0 < 90 } ?? false
    if let length = event.duration, !other { duration = length }
    if var place = event.position, !other {
      if let from = tvFrom, event.duration != nil {
        // A TV that already had this video goes on where it was instead.
        if abs(place - from) > 5 {
          place = from
          tell(session?.seek(from))
        }
        tvFrom = nil
      }
      elapsed = place
      lastProgress = ProcessInfo.processInfo.systemUptime
    } else if event.playing != nil {
      elapsed = now
      lastProgress = ProcessInfo.processInfo.systemUptime
    }
    if let advert = event.advert, advert != self.advert { self.advert = advert }
    if event.ended == true {
      // It says so between two songs as well, so the last word is what comes in the next seconds.
      tvEnd?.cancel()
      let more = queue.indices.contains(index + 1)
      tvEnd = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(more ? 5 : 0.6)) } catch { return }
        guard let self, self.television != nil else { return }
        self.tvEnd = nil
        self.finishedSong()
      }
    } else if let on = event.playing {
      if on {
        tvEnd?.cancel()
        tvEnd = nil
      }
      playing = on
      // An advert counts as loading there; here the button stays a pause button.
      buffering = event.loading == true && event.advert != true
      heardFromTV(loading: event.loading == true)
    }
    listen()
    if ProcessInfo.processInfo.systemUptime - lastNoted > 10 { noteEpisode() }
    publish()
  }
}
