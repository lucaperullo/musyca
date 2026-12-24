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
        route = here || player.television != nil ? .phone : .automatic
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

  /// The home, chosen while this device plays: a silent home takes the queue over at the same second.
  func playThere() async {
    let song = player.current, queue = Array(player.queue.dropFirst(player.index)), at = player.position
    let playing = player.playing
    let items = Array(queue.filter(homeCanPlay).prefix(100))
    guard let state = try? await api.control("status") else { return await select(.home) }
    reached = true
    // Others are listening there, or this song only plays here.
    if state.playing || !playing || items.first?.id != song?.id {
      return await select(.home)
    }
    route = .home
    do {
      follow(try await api.control("set", ["tracks": try serverItems(items)]))
      player.stop()
      if at > 1 { await command("skip", ["index": 0, "offset": Int(at)]) }
    } catch { problem = error.localizedDescription }
  }

  /// Takes the sound off the home: the same song at the same second, and what comes after it. The home
  /// goes on, others may be listening.
  func playHere() async {
    guard remoteTrack != nil, let status else {
      route = .phone
      joined = false
      return
    }
    let list = resolved(Array(playbackQueue.dropFirst(currentIndex))), at = elapsed
    let playing = status.playing
    route = .phone
    joined = false
    detachPlayer()
    await takeOver(list, at: at, playing: playing)
    if playing && player.current != nil {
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
    route = .phone
    await takeOver(list, at: at, playing: true)
  }

  /// Songs that exist only at home are fetched first. What can't be fetched is left out.
  private func takeOver(_ list: [Track], at: Double, playing: Bool) async {
    func fetched(_ song: Track) async -> Bool {
      if song.video != nil || song.saved { return true }
      guard song.remote != nil else { return false }
      try? await api.download(song)
      return song.saved
    }
    var rest = list[...]
    var first: Track?
    var offset = at
    while first == nil, let song = rest.popFirst() {
      if await fetched(song) { first = song } else { offset = 0 }
    }
    // Something else was chosen while it loaded.
    guard route == .phone, remoteTrack == nil, player.current == nil || player.queue.isEmpty else { return }
    guard let first else {
      problem = "These songs can’t be fetched from home right now."
      return
    }
    let ready = [first] + rest.filter { $0.video != nil || $0.saved }
    if playing { player.play(first, in: ready, from: offset) } else { player.wait(first, in: ready, at: offset) }
    let waiting = rest.filter { $0.video == nil && !$0.saved }
    guard !waiting.isEmpty else { return }
    Task {
      for song in waiting {
        guard await fetched(song), let place = list.firstIndex(of: song) else { continue }
        // Before the first of the later ones, as long as this is still that queue.
        let later = Set(list.dropFirst(place + 1).map(\.id))
        guard player.queue.contains(where: { $0.id == first.id }), !player.queue.contains(where: { $0.id == song.id })
        else { return }
        let position = player.queue.indices.first { $0 > player.index && later.contains(player.queue[$0].id) }
        player.queue.insert(song, at: position ?? player.queue.endIndex)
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
        .foregroundStyle(.white).padding(.horizontal, 13).frame(height: small ? 30 : 36)
        .background(.white.opacity(0.14), in: .capsule)
    }.buttonStyle(TouchFeedback())
  }
}
