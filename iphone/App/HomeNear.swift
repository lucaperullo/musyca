import Network
import SwiftUI

/// The home in reach, and whether this device belongs to one.
@MainActor
final class Nearby: ObservableObject {
  @Published fileprivate(set) var homes: [NearbyHome] = []
  @Published var paired = Login.load() != nil
  @Published fileprivate(set) var joining = false
  /// Settings is asked for at the field for the setup code
  @Published var wantsCode = false
  fileprivate var offers = HomeOffers()
  fileprivate var moving = false
  /// No notice for the rest of this run
  func quiet() { offers.quiet() }
  /// The home to offer to a device that has none
  var offered: NearbyHome? { paired ? nil : homes.first }
}

extension Library {
  /// All the time while the app is in front: every 20 s, and at once when the network changes.
  func watchForHomes() async {
    let browser = HomeBrowser()
    browser.changed = { [weak self] homes in
      MainActor.assumeIsolated { self?.nearby.homes = homes }
    }
    browser.found = { [weak self] home in
      MainActor.assumeIsolated { self?.homeSeen(home) }
    }
    let network = NWPathMonitor()
    nonisolated(unsafe) var reports = 0
    network.pathUpdateHandler = { _ in
      // The first report only says how things are.
      reports += 1
      if reports > 1 { browser.look() }
    }
    network.start(queue: .main)
    defer {
      network.cancel()
      browser.stop()
    }
    var looked = -Double.infinity
    var was = online
    while !Task.isCancelled {
      let paired = Login.load() != nil
      if nearby.paired != paired { nearby.paired = paired }
      // A paired home that is out of reach is looked for at once, and then every few seconds.
      let now = ProcessInfo.processInfo.systemUptime
      if now - looked >= (paired && !online ? 5 : 20) || (was && !online) {
        looked = now
        browser.look()
      }
      was = online
      try? await Task.sleep(for: .seconds(1))
    }
  }

  private func homeSeen(_ home: NearbyHome) {
    guard var login = Login.load() else { return offerHome(home) }
    // Only the home whose certificate is the pinned one is followed, and only it sees the key.
    guard home.id == api.pinnedID, !nearby.moving else { return }
    var moved = false
    if let server = login.server {
      moved = server.host != home.host || server.port != home.port
      if moved {
        login.server = HomeSetup(
          name: server.name, host: home.host, port: home.port, cert: server.cert, localOnly: server.localOnly)
      }
    } else {
      HomeRoute.shared.found(home.host)
    }
    guard moved || !online else { return }
    nearby.moving = true
    Task {
      defer { nearby.moving = false }
      if moved {
        // Kept only once it has answered there.
        guard (try? await HomeAPI.pair(login)) != nil else { return }
        UserDefaults.standard.set(home.host, forKey: "host")
        reached = false
      }
      await connectHome()
    }
  }

  func connectHome() async {
    guard let state = try? await api.control("status") else { return }
    receiveSpeakerState(state)
    await refresh()
  }

  /// The notice that a home is here, once the app can be seen.
  func offerHome(_ found: NearbyHome? = nil) {
    guard opened, !nearby.paired, Login.load() == nil, let home = found ?? nearby.offered,
      nearby.offers.take(home.id)
    else { return }
    player.show(
      MusicNotice(
        title: "\(home.name) is here", detail: "Join its music and speakers", icon: "hifispeaker.2.fill",
        action: "Join", run: { [weak self] in self?.join(home) }))
  }

  /// The home asks for its code, this once. Shown over whatever is open.
  private func askCode(_ home: NearbyHome, wrong: String?) async {
    let alert = UIAlertController(
      title: "\(home.name) asks for its code",
      message: wrong ?? "Only this once. Whoever set up this home knows it.", preferredStyle: .alert)
    alert.addTextField {
      $0.placeholder = "Code"
      $0.autocapitalizationType = .none
      $0.autocorrectionType = .no
      $0.returnKeyType = .join
    }
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    let go = UIAlertAction(title: "Join", style: .default) { [weak self, weak alert] _ in
      self?.join(home, code: alert?.textFields?.first?.text ?? "")
    }
    alert.addAction(go)
    alert.preferredAction = go
    for _ in 0..<40 {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      guard var top = scenes.compactMap(\.keyWindow).first?.rootViewController else { return }
      while let next = top.presentedViewController { top = next }
      if !top.isBeingDismissed { return top.present(alert, animated: true) }
      // The question before is still closing.
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  /// Joins with a tap, or opens the place for the setup code.
  func join(_ home: NearbyHome, code: String? = nil) {
    guard home.open else {
      nearby.wantsCode = true
      choosingHome = true
      return
    }
    guard !nearby.joining else { return }
    nearby.joining = true
    Task {
      defer { nearby.joining = false }
      do {
        let device = HomeJoin.deviceName
        let answer = try await HomeJoin.join(home, device: HomeJoin.device(), name: device, code: code)
        // Music playing here stays here.
        let here = remoteTrack == nil && player.playing && player.television == nil
        let before = route
        if here || player.television != nil { stayHere() } else { route = .automatic }
        do {
          try await pairHome(Login(username: "iphone", password: answer.key, server: answer.server))
        } catch {
          route = before
          throw error
        }
        adopt(answer.server)
        nearby.paired = true
        player.show(
          MusicNotice(
            title: "Joined \(home.name)",
            detail: here ? "Your music stays here" : "Its music plays on its speakers",
            icon: "checkmark", action: here ? "Play there" : "Play here",
            run: { Task { if here { await self.playThere() } else { await self.select(.phone) } } }))
        await connectHome()
      } catch let asks as HomeAsks {
        await askCode(home, wrong: code == nil ? nil : asks.errorDescription)
      } catch {
        player.show(
          MusicNotice(title: "Couldn’t join \(home.name)", detail: error.localizedDescription, icon: MusicNotice.warning))
      }
    }
  }

  /// What this device keeps of the home it is paired with.
  func adopt(_ profile: HomeSetup) {
    UserDefaults.standard.set(profile.host, forKey: "host")
    UserDefaults.standard.set(profile.name, forKey: "pairedHomeName")
  }

  /// Every way of pairing goes through here.
  func pairHome(_ login: Login) async throws {
    if Login.load() == nil {
      playlists.forNewHome()
      favourites.neverSynced()
    }
    try await HomeAPI.pair(login)
  }

  /// The login, key, certificate and address go. Playlists and favourites stay.
  func forgetHome() {
    nearby.quiet()
    Login.forget()
    for key in ["host", "pairedHomeName", "localHostOnly"] { UserDefaults.standard.removeObject(forKey: key) }
    route = .automatic
    joined = false
    detachPlayer()
    speakers.snapshot = nil
    online = false
    nearby.paired = false
    reached = false
    tracks = Track.withoutHome(tracks)
    persist()
    favourites.neverSynced()
    playlists.homeForgotten()
  }

  /// A home plays what it has, and online songs unless it only plays its own files.
  func homeCanPlay(_ song: Track) -> Bool { song.remote != nil || (song.video != nil && !localHostOnly) }

  /// What the output is called has to be true: a song only this device has plays here.
  var soundsAtHome: Bool { remoteTrack != nil || (useHome && player.current == nil && player.television == nil) }

  var homeName: String { UserDefaults.standard.string(forKey: "pairedHomeName") ?? Edition.home }

  /// The home, chosen while this device or its TV has music: it goes on there with the same song at the same
  /// second, and what comes after it. What played there before can be brought back. A paused song waits there,
  /// unless the home plays something: that isn't stopped for silence.
  func playThere(_ output: Output = .home) async {
    guard !commandBusy, handing == nil else { return }
    guard player.current != nil else { return await followHome(output) }
    commandBusy = true
    defer { commandBusy = false }
    let before: Status
    do { before = try await api.control("status") } catch {
      // The music stays here. "Automatic" is kept for when the home is back.
      reached = false
      if output == .automatic { route = output }
      player.show(
        MusicNotice(title: "Can’t reach \(homeName)", detail: "Your music stays here", icon: MusicNotice.warning))
      return
    }
    guard let song = player.current else { return await followHome(output) }
    let list = resolved(Array(player.queue.dropFirst(player.index)))
    // The same song if the home can have it, else what comes after it.
    let same = await homeList(song, list)
    let items = same.isEmpty ? Array(list.filter(homeCanPlay).prefix(100)) : same
    guard player.current?.id == song.id else { return }
    let waits = !player.wantsToPlay, at = same.isEmpty ? 0 : player.position
    guard !items.isEmpty, !waits || !before.playing else {
      await followHome(output)
      player.show(
        items.isEmpty
          ? MusicNotice(
            title: "This song only plays here", detail: "\(homeName) plays what you choose next", icon: "hifispeaker.2.fill")
          : MusicNotice(
            title: song.title, detail: "Was paused here", icon: "hifispeaker.2.fill", cover: song, action: "Play there",
            run: { Task { await self.hand(items, of: list, same: !same.isEmpty, to: output, at: at, instead: before) } }))
      return
    }
    await hand(items, of: list, same: !same.isEmpty, to: output, at: waits ? at : nil, waits: waits, instead: before)
  }

  /// - Parameters:
  ///   - same: `items` begins with the song that plays here, maybe as its online version
  ///   - at: where it was, when it doesn't play here now
  ///   - waits: it is paused, and stays so
  private func hand(
    _ items: [Track], of list: [Track], same: Bool, to output: Output, at: Double? = nil, waits: Bool = false,
    instead before: Status
  ) async {
    let fromFeed = discovery.following, others = someoneElses(before), otherAt = before.elapsed
    do {
      var state = try await api.control("set", ["tracks": try serverItems(items)])
      reached = true
      // YouTube can keep the home waiting. Until it has sound, the music goes on here.
      if at == nil && player.playing {
        let turn = UUID()
        handing = turn
        defer { if handing == turn { handing = nil } }
        commandBusy = false
        player.show(MusicNotice(title: "Moving to \(homeName)…", detail: "It goes on here until then", icon: "hifispeaker.2.fill"))
        for _ in 0..<70 where state.loading == true || !state.playing {
          try await Task.sleep(for: .milliseconds(400))
          // Something else was chosen, here or there.
          guard handing == turn, player.current != nil else { return }
          state = speakers.snapshot ?? state
          guard state.tracks?.first?.id == items.first?.id else { return }
        }
        guard handing == turn else { return }
        commandBusy = true
      }
      // It went on here meanwhile.
      let place = items.firstIndex { $0.id == player.current?.id } ?? (same && player.current?.id == list.first?.id ? 0 : nil)
      let playing = !waits && (player.wantsToPlay || at != nil)
      let second = at ?? (place == nil ? 0 : player.position + (player.playing ? 0.6 : 0))
      // A jump keeps the home silent until it has arrived, so a paused song isn't heard for a moment.
      if waits || (place ?? 0) > 0 || second > 1 {
        state = try await api.control("skip", ["index": place ?? 0, "offset": Int(second.rounded())])
      }
      player.leaveTV()
      player.stop()
      route = output
      sent = Set(items.map(\.id))
      follow(state)
      if fromFeed { discovery.carried(items, of: list) }
      // It was paused here while it moved.
      if !playing { follow(try await api.control("stop")) }
      if let others { offerUndo(others, at: otherAt) }
    } catch {
      let refused = error as? HomeError
      player.show(
        MusicNotice(
          title: refused == nil ? "\(homeName) doesn’t answer" : "\(homeName) can’t play it", detail: "Your music stays here",
          icon: MusicNotice.warning))
    }
  }

  /// What someone else played at home made room for this. One tap brings it back.
  func offerUndo(_ before: Status, at: Double) {
    let other = resolved(before.tracks ?? [])
    guard other.indices.contains(before.currentIndex), other[before.currentIndex].id != remoteTrack?.id else { return }
    player.show(
      MusicNotice(
        title: "Playing on \(homeName)", detail: "Instead of \(other[before.currentIndex].title)",
        icon: "hifispeaker.2.fill", action: "Undo",
        run: { Task { await self.giveBack(other, index: before.currentIndex, at: at) } }))
  }

  /// The home gets back what it played, and the music from here goes on here.
  private func giveBack(_ other: [Track], index: Int, at: Double) async {
    await playHere(leaving: true)
    let from = max(0, min(index, other.count - 100))
    do {
      let items = try serverItems(Array(other.dropFirst(from).prefix(100)))
      receiveSpeakerState(try await api.control("set", ["tracks": items]))
      receiveSpeakerState(try await api.control("skip", ["index": index - from, "offset": Int(at)]))
      player.show(
        MusicNotice(title: "\(homeName) plays its music again", detail: "Yours goes on here", icon: "hifispeaker.2.fill"))
    } catch { problem = error.localizedDescription }
  }

  /// This device put on what the home plays, and nobody else listens to it on a device of theirs.
  private var onlyMine: Bool {
    guard let song = remoteTrack, let status else { return false }
    return (sent.contains(song.id) || discovery.following) && (status.listeners ?? 0) <= (joined ? 1 : 0)
  }

  /// The home stops as soon as this list, taken from it, is heard here or on the TV.
  private func hush(_ list: [Track]) {
    guard let id = player.current?.id else { return }
    let ids = Set(list.map(\.id))
    Task {
      for _ in 0..<75 where player.current?.id == id && (player.buffering || !player.playing) {
        try? await Task.sleep(for: .milliseconds(400))
      }
      // It didn't start here, the music went back, or someone put on something else there meanwhile.
      guard player.streamError == nil, route == .phone, remoteTrack == nil, let now = speakers.snapshot, now.playing,
        let songs = now.tracks, songs.indices.contains(now.currentIndex), ids.contains(songs[now.currentIndex].id)
      else { return }
      // It went on there while this device was still loading.
      if songs[now.currentIndex].id == player.current?.id, now.elapsed - player.position > 3 { player.seek(now.elapsed) }
      speakers.command(self, "stop")
    }
  }

  /// From the home to a TV that has just been connected.
  func leaveHome(for tv: TVDevice) async {
    let list = resolved(Array(playbackQueue.dropFirst(currentIndex))), at = elapsed
    let playing = status?.playing == true, mine = onlyMine, fromFeed = discovery.following
    stayHere()
    detachPlayer()
    await takeOver(list, at: at, playing: playing)
    guard player.current != nil, player.television?.id == tv.id else { return }
    if fromFeed { discovery.carried(player.queue, of: list) }
    let on = playing && !mine
    if playing && mine { hush(list) }
    player.show(
      MusicNotice(
        title: playing ? "Playing on \(tv.name)" : "Connected to \(tv.name)", detail: on ? "\(homeName) plays on" : player.current?.title ?? "", icon: "tv",
        action: on ? "Pause it there" : nil, run: on ? { self.speakers.command(self, "stop") } : nil))
  }

  /// Takes the sound off the home: the same song at the same second, and what comes after it. The home
  /// stops if the music came from this device; otherwise it goes on, others may be listening.
  /// - Parameter leaving: the home is about to get other music
  func playHere(leaving: Bool = false) async {
    if handing != nil {
      handing = nil
      player.dismissNotice()
      return speakers.command(self, "stop")
    }
    guard remoteTrack != nil, let status else {
      stayHere(byHand: true)
      joined = false
      return
    }
    let list = resolved(Array(playbackQueue.dropFirst(currentIndex))), at = elapsed
    let playing = status.playing, mine = onlyMine, fromFeed = discovery.following
    stayHere(byHand: true)
    joined = false
    detachPlayer()
    await takeOver(list, at: at, playing: playing)
    if fromFeed && player.current != nil { discovery.carried(player.queue, of: list) }
    guard playing, !leaving, player.current != nil else { return }
    if mine {
      hush(list)
      player.show(MusicNotice(title: "Playing here now", detail: "\(homeName) stops", icon: Output.deviceIcon))
    } else {
      player.show(
        MusicNotice(
          title: "Playing here now", detail: "\(homeName) plays on", icon: Output.deviceIcon,
          action: "Pause it there",
          run: { self.speakers.command(self, "stop") }))
    }
  }

  /// After the home went out of reach.
  func goOn(_ list: [Track], at: Double) async {
    if remoteTrack != nil { return await playHere() }
    stayHere()
    await takeOver(list, at: at, playing: true)
  }

  /// A song that only the home has, chosen where the home can't be asked for it: its online version plays.
  func playAway(_ song: Track, list: [Track], offset: Double = 0) async {
    let place = list.firstIndex { $0.id == song.id } ?? 0
    let rest = list.isEmpty ? [song] : Array(list.dropFirst(place).prefix(100))
    let mine = busy == nil
    if mine { busy = "Looking for \(song.title)" }
    defer { if mine { busy = nil } }
    // "Play" and "Shuffle" start with the first one that plays. A chosen song isn't swapped for the next.
    await takeOver(rest, at: offset, playing: true, only: place > 0 || list.count < 2)
  }

  /// It can start right now. A TV only plays videos.
  private func atHand(_ song: Track) -> Bool { song.video != nil || (song.saved && player.television == nil) }

  /// The song as it plays on this device: what only the home has is fetched there, or else its online version is
  /// taken. It throws when the catalogue can't be reached.
  private func playable(_ song: Track) async throws -> Track? {
    if atHand(song) { return song }
    if online && song.remote != nil && player.television == nil {
      try? await api.download(song)
      if song.saved { return song }
    }
    return try await standIn(for: song)
  }

  /// The online version of a song that not every place has.
  func standIn(for song: Track) async throws -> Track? {
    if let known = standIns[song.id] { return known }
    var results = try await Catalog.find(StandIn.query(song))
    // Now and then the first answer is empty.
    if results.isEmpty { results = try await Catalog.find(StandIn.query(song)) }
    let found = StandIn.pick(song, from: results).map(Track.online)
    standIns[song.id] = found
    return found
  }

  /// The list goes on here. What can't be had is left out, unless only its first song was asked for.
  private func takeOver(_ list: [Track], at: Double, playing: Bool, only: Bool = false) async {
    let route = route, before = player.current?.id
    var rest = list[...]
    var first: Track?, chosen: Track?
    var offset = at
    while first == nil, let song = rest.popFirst() {
      first = try? await playable(song)
      chosen = song
      if first == nil {
        offset = 0
        if only { break }
      }
    }
    // Something else was chosen while it loaded.
    guard self.route == route, remoteTrack == nil, player.current?.id == before else { return }
    guard let first else {
      player.show(
        MusicNotice(
          title: only ? "“\(list.first?.title ?? "")” is only at home" : "These songs are only at home",
          detail: online ? "It can’t be fetched right now." : "Connect to your home Wi‑Fi to play \(only ? "it" : "them").",
          icon: MusicNotice.warning))
      return
    }
    let later = Array(rest)
    var ready = later.map { atHand($0) ? $0 : nil }
    let queue = [first] + ready.compactMap { $0 }
    if playing { player.play(first, in: queue, from: offset) } else { player.wait(first, in: queue, at: offset) }
    if first.id != chosen?.id {
      player.show(MusicNotice(title: "Playing it from YouTube Music", detail: "Your own copy is at home", icon: "icloud.fill"))
    }
    guard ready.contains(where: { $0 == nil }) else { return }
    Task {
      for (i, song) in later.enumerated() where ready[i] == nil {
        // Without the catalogue the others can't be found either.
        let answer: Track?
        do { answer = try await playable(song) } catch { return }
        guard let next = answer else { continue }
        // In its place, as long as this is still that queue.
        guard player.queue.contains(where: { $0.id == first.id }) else { return }
        guard !player.queue.contains(where: { $0.id == next.id }) else { continue }
        ready[i] = next
        let after = Set(ready.dropFirst(i + 1).compactMap { $0?.id })
        let position = player.queue.indices.first { $0 > player.index && after.contains(player.queue[$0].id) }
        player.queue.insert(next, at: position ?? player.queue.endIndex)
      }
    }
  }
}

extension HomeJoin {
  /// How the home lists this device. A Mac would call itself an iPad here.
  @MainActor static var deviceName: String {
    #if targetEnvironment(macCatalyst)
      var name = [CChar](repeating: 0, count: 256)
      gethostname(&name, 255)
      let host = String(cString: name).split(separator: ".").first.map(String.init) ?? ""
      return host.isEmpty ? "Mac" : host.replacingOccurrences(of: "-", with: " ")
    #else
      UIDevice.current.name
    #endif
  }
}

/// Beside the output line: the home that is there to join.
struct JoinPill: View {
  @ObservedObject var library: Library
  @ObservedObject var nearby: Nearby
  var body: some View {
    if let home = nearby.offered {
      Button { library.join(home) } label: {
        HStack(spacing: 6) {
          Image(systemName: "hifispeaker.2.fill").font(.caption)
          Text(nearby.joining ? "Joining…" : "Join \(home.name)").lineLimit(1)
        }.font(.subheadline.weight(.semibold)).foregroundStyle(.white)
          .padding(.horizontal, 13).frame(height: 30).background(Color.pink.gradient, in: .capsule)
      }.buttonStyle(TouchFeedback()).disabled(nearby.joining)
    }
  }
}

/// The big player's way off the home.
struct PlayHereButton: View {
  @ObservedObject var library: Library
  var small = false
  var body: some View {
    Button { Task { await library.playHere() } } label: {
      Label("Play here", systemImage: Output.deviceIcon).font(.subheadline.weight(.semibold)).lineLimit(1)
        // A home with a long name gets shorter first.
        .fixedSize()
        .foregroundStyle(.white).padding(.horizontal, 13).frame(height: small ? 30 : 36)
        .background(.white.opacity(0.14), in: .capsule)
    }.buttonStyle(TouchFeedback())
  }
}
