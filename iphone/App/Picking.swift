import AVFAudio
import SwiftUI

/// Music that someone picks. Every list and every single song starts here.
extension Library {
  private var personal: Bool {
    let kinds: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .carAudio]
    return AVAudioSession.sharedInstance().currentRoute.outputs.contains { kinds.contains($0.portType) }
  }

  private var moment: OutputChoice.Moment {
    OutputChoice.Moment(
      here: route == .phone, online: online, homePlays: speakers.snapshot?.playing == true, playsHere: player.playing,
      personal: personal, now: ProcessInfo.processInfo.systemUptime)
  }

  /// This device is the output from now on.
  func stayHere(byHand: Bool = false) {
    route = .phone
    choice.byHand = byHand
  }

  /// - Parameters:
  ///   - alone: the list only surrounds the song, as search results do. A home that plays goes on with its own list after it.
  ///   - output: asked for by name
  func start(_ song: Track, in list: [Track], offset: Double = 0, alone: Bool = false, on output: Output? = nil) async {
    if let output {
      player.leaveTV()
      if output == .phone { stayHere(byHand: true) } else { route = output }
    }
    if player.television != nil { return player.play(song, in: list) }
    // The last tap counts, also when the home still answers the one before.
    let turn = UUID()
    picked = turn
    while commandBusy {
      try? await Task.sleep(for: .milliseconds(40))
      guard picked == turn else { return }
    }
    commandBusy = true
    defer { commandBusy = false }
    handing = nil
    if choice.goesHome(moment) {
      let list = await homeList(song, list)
      guard picked == turn else { return }
      if !list.isEmpty {
        if await startAtHome(list, offset: offset, alone: alone, turn: turn) {
          if song.video == nil && !song.saved { Task { await save(song) } }
          return
        }
        guard picked == turn else { return }
      }
    }
    await startHere(song, in: list, offset: offset)
  }

  /// What the home gets of a list: from the picked song on, without what only this device has. If that is the
  /// picked song itself, its online version goes there. Nothing when there is none.
  func homeList(_ song: Track, _ list: [Track]) async -> [Track] {
    let all = resolved(list)
    let place = all.firstIndex { $0.id == song.id }
    var rest = place.map { Array(all.dropFirst($0)) } ?? resolved([song])
    if !homeCanPlay(rest[0]) {
      guard !localHostOnly, let online = try? await standIn(for: rest[0]) else { return [] }
      rest[0] = online
    }
    return Array(rest.filter(homeCanPlay).prefix(100))
  }

  private func startAtHome(_ list: [Track], offset: Double, alone: Bool, turn: UUID) async -> Bool {
    let before = speakers.snapshot, at = before?.elapsed ?? 0, wasHere = route == .phone
    let between = alone && before?.playing == true
    speakers.revision += 1
    var list = between ? Array(list.prefix(1)) : list
    var state: Status?, refusal: String?
    let asking = Task { [title = list[0].title] in
      try await Task.sleep(for: .seconds(1.2))
      player.show(MusicNotice(title: "Asking \(homeName)…", detail: title, icon: "hifispeaker.2.fill"))
    }
    defer { asking.cancel() }
    for attempt in 0..<2 where state == nil {
      do {
        state = try await api.control(between ? "now" : "set", ["tracks": try serverItems(list)], patience: 5)
      } catch let no as HomeError {
        refusal = no.localizedDescription
        // Its files may have changed since the app last asked.
        guard attempt == 0, let files = try? await api.songs() else { break }
        let there = Set(files.compactMap(\.remote)), first = list[0].id
        list.removeAll { $0.video == nil && !there.contains($0.remote ?? "") }
        if list.first?.id != first { break }
      } catch {
        // No answer. It may have heard it all the same.
        guard let now = try? await api.control("status", patience: 2.5) else { break }
        if now.playing, now.revision != before?.revision,
          now.tracks.map({ $0.indices.contains(now.currentIndex) && $0[now.currentIndex].id == list[0].id }) == true
        { state = now }
      }
      guard picked == turn else { return true }
    }
    guard let state else {
      stayHere()
      player.show(
        MusicNotice(
          title: refusal == nil ? "\(homeName) doesn’t answer" : "\(homeName) can’t play it", detail: "It plays here for now",
          icon: MusicNotice.warning, action: "Try there", run: { Task { await self.playThere() } }))
      return false
    }
    if wasHere { route = .automatic }
    reached = true
    player.stop()
    remoteTrack = nil
    let others = between ? nil : before.flatMap(someoneElses)
    sent = Set(list.map(\.id)).union(between ? sent : [])
    follow(state)
    if offset > 0 { try? await remoteSeek(offset) }
    if let others {
      offerUndo(others, at: at)
    } else if wasHere {
      player.show(
        MusicNotice(
          title: "Playing on \(homeName)", detail: list[0].title, icon: "hifispeaker.2.fill", cover: list[0],
          action: "Play here", run: { Task { await self.playHere() } }))
    }
    return true
  }

  /// What the home plays, if it isn't what this device sent there.
  func someoneElses(_ state: Status) -> Status? {
    guard state.playing, let songs = state.tracks, songs.indices.contains(state.currentIndex),
      !sent.contains(songs[state.currentIndex].id)
    else { return nil }
    return state
  }

  private func startHere(_ song: Track, in list: [Track], offset: Double) async {
    if remoteTrack != nil {
      remoteTrack = nil
      status = nil
    }
    if song.video == nil {
      readLyrics(song)
      if !song.saved, online, let live = resolved([song]).first, live.remote != nil { await save(live, quiet: true) }
      guard song.saved else { return await playAway(song, list: list, offset: offset) }
    }
    player.play(song, in: list.filter { $0.video != nil || $0.saved })
    if offset > 0 { player.seek(offset) }
  }
}
