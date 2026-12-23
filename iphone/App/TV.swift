import Foundation
import Network

// Playing a song's video on a TV, in the TV's own YouTube app. This app only says what to play and is the
// remote control. Ported from the desktop app's tv.cjs. A TV is found by Google Cast, or linked with the
// code its YouTube app shows. Nothing of the interface here: the checks compile this on its own.

struct TVError: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
  static let notThere = TVError("The TV didn’t answer. Check that it is on and in the same Wi-Fi.")
}

struct TVDevice: Identifiable, Hashable, Sendable {
  enum Way: String, Sendable { case cast, code }
  let id: String
  let name: String
  let way: Way
  /// The number YouTube knows the screen by, for a linked one
  var screen: String?
  /// Where a Cast one is
  var endpoint: NWEndpoint?

  static func linked(_ name: String, screen: String) -> TVDevice {
    TVDevice(id: "code:" + screen, name: name, way: .code, screen: screen)
  }
}

/// TVs linked with a code, remembered by name and screen number.
struct LinkedTVs {
  var store = UserDefaults.standard
  private struct Saved: Codable { let name: String; let screen: String }
  var all: [TVDevice] {
    let saved = store.data(forKey: "tvs").flatMap { try? JSONDecoder().decode([Saved].self, from: $0) }
    return (saved ?? []).map { .linked($0.name, screen: $0.screen) }
  }
  func add(_ tv: TVDevice) { write([tv] + all.filter { $0.id != tv.id }) }
  func remove(_ tv: TVDevice) { write(all.filter { $0.id != tv.id }) }
  private func write(_ list: [TVDevice]) {
    let saved = list.prefix(12).compactMap { tv in tv.screen.map { Saved(name: tv.name, screen: $0) } }
    if let data = try? JSONEncoder().encode(saved) { store.set(data, forKey: "tvs") }
  }
}

// MARK: - Finding them

@MainActor
final class TVFinder {
  private var browser: NWBrowser?

  func start(_ found: @escaping ([TVDevice]) -> Void) {
    stop()
    let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_googlecast._tcp", domain: nil), using: NWParameters())
    browser.browseResultsChangedHandler = { results, _ in
      let list = results.compactMap { result -> TVDevice? in
        guard case .bonjour(let text) = result.metadata, let id = text["id"] else { return nil }
        // The first capability is a picture. Speakers have none.
        guard (Int(text["ca"] ?? "") ?? 0) & 1 == 1 else { return nil }
        return TVDevice(id: "cast:" + id, name: text["fn"] ?? "TV", way: .cast, endpoint: result.endpoint)
      }
      // One TV can answer on more than one network interface.
      let once = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      MainActor.assumeIsolated { found(once.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
    }
    browser.start(queue: .main)
    self.browser = browser
  }

  func stop() {
    browser?.cancel()
    browser = nil
  }
}

// MARK: - Opening YouTube there, by Cast

/// One Cast connection, only as long as it takes to hear the screen's number.
final class CastOpening: @unchecked Sendable {
  private static let youtube = "233637DE"  // YouTube's number among the Cast apps
  private let queue = DispatchQueue(label: "tv.cast")
  private let connection: NWConnection
  private var left = Data()
  private var app = ""
  private var ask: DispatchSourceTimer?
  private var done: CheckedContinuation<String, Error>?

  private init(_ endpoint: NWEndpoint) {
    let tls = NWProtocolTLS.Options()
    // A TV signs its own certificate, so there is no one to vouch for it. Nothing secret is sent, and
    // only this connection accepts it.
    sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, accept in accept(true) }, queue)
    connection = NWConnection(to: endpoint, using: NWParameters(tls: tls))
  }

  static func screen(at endpoint: NWEndpoint, within seconds: Double = 25) async throws -> String {
    let opening = CastOpening(endpoint)
    return try await withCheckedThrowingContinuation { opening.start($0, seconds) }
  }

  private func start(_ continuation: CheckedContinuation<String, Error>, _ seconds: Double) {
    queue.async {
      self.done = continuation
      self.connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
          self.say("receiver-0", "cast.tp.connection", ["type": "CONNECT"])
          self.say("receiver-0", "cast.receiver", ["type": "LAUNCH", "appId": Self.youtube, "requestId": 1])
          self.receive()
        case .failed: self.end(.failure(TVError.notThere))
        default: break
        }
      }
      let timer = DispatchSource.makeTimerSource(queue: self.queue)
      timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
      timer.setEventHandler {
        if !self.app.isEmpty { self.say(self.app, "youtube.mdx", ["type": "getMdxSessionStatus"]) }
      }
      timer.resume()
      self.ask = timer
      self.queue.asyncAfter(deadline: .now() + seconds) { self.end(.failure(TVError.notThere)) }
      self.connection.start(queue: self.queue)
    }
  }

  private func end(_ result: Result<String, Error>) {
    guard let done else { return }
    self.done = nil
    ask?.cancel()
    ask = nil
    connection.stateUpdateHandler = nil
    connection.cancel()
    done.resume(with: result)
  }

  private func receive() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
      guard self.done != nil else { return }
      if let data { self.left.append(data) }
      while self.done != nil, self.left.count > 4 {
        let size = self.left.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard size < 1 << 20 else { return self.end(.failure(TVError.notThere)) }
        guard self.left.count >= 4 + size else { break }
        let body = [UInt8](self.left.dropFirst(4).prefix(size))
        self.left = Data(self.left.dropFirst(4 + size))
        self.hear(body)
      }
      if complete || error != nil { return self.end(.failure(TVError.notThere)) }
      self.receive()
    }
  }

  private func hear(_ body: [UInt8]) {
    var at = 0
    func number() -> Int {
      var value = 0, shift = 0
      while at < body.count, shift < 56 {
        let byte = body[at]
        at += 1
        value |= Int(byte & 127) << shift
        if byte < 128 { break }
        shift += 7
      }
      return value
    }
    var fields: [Int: String] = [:]
    while at < body.count {
      let key = number(), size = number()
      if key & 7 == 2 {
        guard size >= 0, size <= body.count - at else { break }
        fields[key >> 3] = String(decoding: body[at..<at + size], as: UTF8.self)
        at += size
      }
    }
    guard let message = (try? JSONSerialization.jsonObject(with: Data((fields[6] ?? "{}").utf8))) as? [String: Any]
    else { return }
    let type = message["type"] as? String
    if type == "PING" { say(fields[2] ?? "receiver-0", "cast.tp.heartbeat", ["type": "PONG"]) }
    if type == "LAUNCH_ERROR" { return end(.failure(TVError("The TV couldn’t open YouTube."))) }
    let apps = (message["status"] as? [String: Any])?["applications"] as? [[String: Any]]
    let running = apps?.first { $0["appId"] as? String == Self.youtube }?["transportId"] as? String
    if let running, running != app {
      app = running
      say(app, "cast.tp.connection", ["type": "CONNECT"])
      say(app, "youtube.mdx", ["type": "getMdxSessionStatus"])
    }
    if type == "mdxSessionStatus", let screen = (message["data"] as? [String: Any])?["screenId"] as? String, !screen.isEmpty {
      end(.success(screen))
    }
  }

  /// One message of the Cast protocol: six protobuf fields after their length.
  private func say(_ to: String, _ space: String, _ payload: [String: Any]) {
    func field(_ number: UInt8, _ text: Data) -> Data {
      var data = Data([number << 3 | 2])
      var left = text.count
      repeat {
        data.append(left > 127 ? UInt8(left & 127) | 128 : UInt8(left))
        left >>= 7
      } while left > 0
      return data + text
    }
    guard let json = try? JSONSerialization.data(withJSONObject: payload) else { return }
    var body = Data([8, 0])
    body += field(2, Data("sender-0".utf8))
    body += field(3, Data(to.utf8))
    body += field(4, Data("urn:x-cast:com.google.\(space)".utf8))
    body += Data([40, 0])
    body += field(6, json)
    let size = UInt32(body.count)
    let head = Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: size >> $0) })
    connection.send(content: head + body, completion: .contentProcessed { _ in })
  }
}

// MARK: - The remote control

/// What the TV said: only the fields that changed.
struct TVEvent: Sendable {
  var video: String?
  /// Seconds
  var position: Double?
  var duration: Double?
  var playing: Bool?
  var loading: Bool?
  /// An advert, which YouTube shows on TVs. Its time and length aren't the song's.
  var advert: Bool?
  var ended: Bool?
  /// 0 to 100
  var volume: Double?
  var gone = false
}

/// Connected until `close`, over YouTube's Lounge: commands are posted, and what the TV does comes back
/// on a request that stays open.
@MainActor
final class TVSession {
  private static let lounge = "https://www.youtube.com/api/lounge"
  private static let web: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    return URLSession(configuration: config)
  }()

  private let screen: String
  private let tell: (TVEvent) -> Void
  private let me: [String: String]
  private var token = ""
  private var sid = ""
  private var session = ""
  private var last = 0
  private var turn = 1
  private var sent = 0
  private var open = true
  private var woken = false
  private var reading: Task<Void, Error>?
  private var starting: Task<Void, Error>?
  private var chain: Task<Void, Never>?

  private init(screen: String, tell: @escaping (TVEvent) -> Void) {
    self.screen = screen
    self.tell = tell
    me = ["device": "REMOTE_CONTROL", "id": UUID().uuidString, "name": Edition.name, "app": "youtube-desktop", "mdx-version": "3"]
  }

  static func connect(_ tv: TVDevice, tell: @escaping (TVEvent) -> Void) async throws -> TVSession {
    let screen: String
    if tv.way == .cast {
      guard let endpoint = tv.endpoint else { throw TVError("Look for this TV again.") }
      screen = try await CastOpening.screen(at: endpoint)
    } else {
      guard let known = tv.screen else { throw TVError("This TV has to be linked again.") }
      screen = known
    }
    let link = TVSession(screen: screen, tell: tell)
    do { try await link.start() } catch let error as TVError { throw error } catch { throw TVError.notThere }
    Task { await link.listen() }
    return link
  }

  /// The TV behind the code from YouTube's settings.
  static func link(_ code: String) async throws -> TVDevice {
    let digits = code.filter { $0.isASCII && $0.isNumber }
    if digits.count >= 10, let (data, status) = try? await post("pairing/get_screen", ["pairing_code": digits]), status == 200,
      let screen = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["screen"] as? [String: Any],
      let id = screen["screenId"] as? String
    {
      let name = screen["name"] as? String ?? ""
      return .linked(name.isEmpty ? "TV" : name, screen: id)
    }
    throw TVError("That code isn’t valid any more. Ask the TV for a new one.")
  }

  // MARK: Commands, one after another in the order they were asked for

  /// Ids in the order they play, from `index` at `seconds`.
  @discardableResult
  func play(_ ids: [String], index: Int, seconds: Double) -> Task<Void, Error> {
    let list = ids.filter(Self.isVideo)
    guard !list.isEmpty else { return Task {} }
    let at = ids.indices.contains(index) ? max(0, list.firstIndex(of: ids[index]) ?? 0) : 0
    // TVs take long lists badly. What follows is enough for hours.
    let from = max(0, at - 5), some = Array(list[from..<min(list.count, from + 100)])
    return send("setPlaylist", [
      "videoId": some[at - from], "videoIds": some.joined(separator: ","), "currentIndex": "\(at - from)",
      "currentTime": "\(Int(max(0, seconds)))", "audioOnly": "false", "listId": "",
    ])
  }
  @discardableResult func add(_ id: String) -> Task<Void, Error> { send("addVideo", ["videoId": id]) }
  @discardableResult func resume() -> Task<Void, Error> { send("play") }
  @discardableResult func pause() -> Task<Void, Error> { send("pause") }
  @discardableResult func next() -> Task<Void, Error> { send("next") }
  @discardableResult func previous() -> Task<Void, Error> { send("previous") }
  @discardableResult func seek(_ seconds: Double) -> Task<Void, Error> { send("seekTo", ["newTime": "\(Int(max(0, seconds)))"]) }
  /// 0 to 100
  @discardableResult func volume(_ level: Double) -> Task<Void, Error> { send("setVolume", ["volume": "\(Int(level.rounded()))"]) }
  /// Asks how things stand. The TV answers with events.
  func catchUp() {
    _ = send("getNowPlaying")
    _ = send("getVolume")
  }

  /// After the app was away: the waiting request is most likely dead. Ask again from where it was.
  func wake() {
    guard open else { return }
    woken = true
    reading?.cancel()
    catchUp()
  }

  /// Leaves once everything asked before has gone out.
  @discardableResult
  func close() -> Task<Void, Never> {
    let before = chain
    let bye = Task { [self] in
      await before?.value
      guard open else { return }
      let fields = ["ui": "", "TYPE": "terminate", "clientDisconnectReason": "MDX_SESSION_DISCONNECT_REASON_DISCONNECTED_BY_USER"]
      turn += 1
      _ = try? await Self.post(query(["RID": "\(turn)"]), fields)
      finish(lost: false)
    }
    chain = bye
    return bye
  }

  private func send(_ command: String, _ fields: [String: String] = [:]) -> Task<Void, Error> {
    let before = chain
    let task = Task { [self] in
      await before?.value
      try await deliver(command, fields)
    }
    chain = Task { _ = try? await task.value }
    return task
  }

  private func deliver(_ command: String, _ fields: [String: String]) async throws {
    guard open else { return }
    func post() async throws -> Int {
      var body = ["count": "1", "ofs": "\(sent)", "req0__sc": command]
      for (key, value) in fields { body["req0_" + key] = value }
      turn += 1
      return try await Self.post(query(["RID": "\(turn)"]), body).1
    }
    var status = try await post()
    if status != 200 {
      try await start()
      // The waiting request still names the old session.
      woken = true
      reading?.cancel()
      status = try await post()
    }
    sent += 1
    if status != 200 { throw TVError.notThere }
  }

  // MARK: The session

  private func query(_ more: [String: String]) -> String {
    var fields = me.merging(["loungeIdToken": token, "VER": "8", "CVER": "1", "v": "2"]) { $1 }
    if !sid.isEmpty { fields["SID"] = sid; fields["gsessionid"] = session }
    return "bc/bind?" + Self.form(fields.merging(more) { $1 })
  }

  private static func form(_ fields: [String: String]) -> String {
    let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*")
    return fields.map { key, value in
      "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")"
    }.joined(separator: "&")
  }

  private static func request(_ path: String, _ fields: [String: String]) -> URLRequest {
    var request = URLRequest(url: URL(string: "\(lounge)/\(path)")!, timeoutInterval: 12)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(form(fields).utf8)
    return request
  }
  private static func post(_ path: String, _ fields: [String: String]) async throws -> (Data, Int) {
    let (data, response) = try await web.data(for: request(path, fields))
    return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
  }

  /// One at a time, whoever asks.
  private func start() async throws {
    if let starting { return try await starting.value }
    let task = Task { [self] in
      defer { starting = nil }
      let (data, status) = try await Self.post("pairing/get_lounge_token_batch", ["screen_ids": screen])
      let screens = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["screens"] as? [[String: Any]]
      guard status == 200, let fresh = screens?.first?["loungeToken"] as? String else {
        throw TVError("This TV has to be linked again.")
      }
      token = fresh
      sid = ""
      session = ""
      last = 0
      sent = 0
      turn += 1
      let (answer, code) = try await Self.post(query(["RID": "\(turn)"]), ["count": "0"])
      guard code == 200 else { throw TVError.notThere }
      var frames = Frames()
      for byte in answer { frames.take(byte).forEach(heard) }
      guard !sid.isEmpty else { throw TVError.notThere }
    }
    starting = task
    try await task.value
  }

  private struct Refused: Error {}

  private func poll() async throws {
    var request = URLRequest(
      url: URL(string: "\(Self.lounge)/\(query(["RID": "rpc", "CI": "0", "AID": "\(last)", "TYPE": "xmlhttp"]))")!,
      timeoutInterval: 120)
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
    let (bytes, response) = try await Self.web.bytes(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Refused() }
    var frames = Frames()
    for try await byte in bytes {
      for event in frames.take(byte) { heard(event) }
      if !open { return }
    }
  }

  private func listen() async {
    var failures = 0
    while open && failures < 5 {
      let began = Date()
      woken = false
      let task = Task { try await poll() }
      reading = task
      do {
        try await task.value
        failures = 0
      } catch is Refused {
        failures += 1
        if open { try? await start() }
      } catch {
        if woken { failures = 0 } else if Date().timeIntervalSince(began) < 5 { failures += 1 }
      }
      if open { try? await Task.sleep(for: .seconds(failures > 0 ? Double(failures) : 0.1)) }
    }
    finish(lost: true)
  }

  private func finish(lost: Bool) {
    guard open else { return }
    open = false
    reading?.cancel()
    if lost { tell(TVEvent(gone: true)) }
  }

  /// The answers are pieces of JSON, each after its length in characters.
  private struct Frames {
    private var bytes = Data()
    private var text: [UInt16] = []
    mutating func take(_ byte: UInt8) -> [[Any]] {
      bytes.append(byte)
      // Both are whole characters of their own, so nothing is cut in half here.
      guard byte == 10 || byte == 93 else { return [] }
      text += String(decoding: bytes, as: UTF8.self).utf16
      bytes.removeAll(keepingCapacity: true)
      var events: [[Any]] = []
      while let cut = text.firstIndex(of: 10) {
        guard let size = Int(String(decoding: text[..<cut], as: UTF16.self).trimmingCharacters(in: .whitespaces)), size >= 0
        else {
          text.removeFirst(cut + 1)
          continue
        }
        guard text.count - cut - 1 >= size else { break }
        let part = String(decoding: text[cut + 1..<cut + 1 + size], as: UTF16.self)
        text.removeFirst(cut + 1 + size)
        if let list = (try? JSONSerialization.jsonObject(with: Data(part.utf8))) as? [[Any]] { events += list }
      }
      return events
    }
  }

  private func heard(_ message: [Any]) {
    guard message.count > 1, let number = message[0] as? Int, let body = message[1] as? [Any],
      let name = body.first as? String
    else { return }
    last = max(last, number)
    let value = body.count > 1 ? body[1] : ""
    let fields = value as? [String: Any]
    func real(_ key: String) -> Double? {
      if let text = fields?[key] as? String { return Double(text) }
      return fields?[key] as? Double
    }
    switch name {
    case "c": sid = value as? String ?? ""
    case "S": session = value as? String ?? ""
    case "nowPlaying", "onStateChange":
      let state = real("state").map(Int.init), advert = state == 1081
      var event = TVEvent()
      if let video = fields?["videoId"] as? String, !video.isEmpty { event.video = video }
      if !advert { event.position = real("currentTime") }
      if !advert, let length = real("duration"), length > 0 { event.duration = length }
      if let state {
        event.playing = [1, 3, 1081].contains(state)
        event.loading = [3, 1081].contains(state)
        event.advert = advert
        event.ended = state == 0
      }
      tell(event)
    case "onVolumeChanged": tell(TVEvent(volume: real("volume")))
    case "loungeScreenDisconnected": finish(lost: true)
    default: break
    }
  }

  private static func isVideo(_ id: String) -> Bool { id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil }
}
