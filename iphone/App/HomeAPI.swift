import Foundation
import Security

struct Word: Codable, Equatable {
  var start: Double
  var end: Double
  let text: String
  var lineNumber: Int?
  var matched: Bool?
}

struct Status: Decodable, Equatable {
  var tracks: [Track]?
  var loading: Bool?
  var sequence: Int64?
  var cueVersion: Int64?
  var heartVersion: Int64?
  var heartAliases: [String:String]?
  var hearts: [Track]?
  var sampleUs: Int64?
  var processingMs: Double?
  var anchor: TimeInterval?
  func precedes(_ old: Status?) -> Bool {
    guard let old else { return false }
    if sequence != old.sequence { return (sequence ?? 0) < (old.sequence ?? 0) }
    return (sampleUs ?? 0) < (old.sampleUs ?? 0)
  }
  var elapsed: Double {
    guard playing, loading != true, let anchor else { return position }
    return position + max(0, ProcessInfo.processInfo.systemUptime - anchor)
  }
  var saving: [String]?
  var saved: [String]?
  var saveFailed: [String]?
  var downloading: String?
  var progress: Int?
  var buffered: [String]?
  var prefetching: String?
  var preparing: [String]?
  var bufferIssues: [String:String]?
  var multiroom: Bool?
  var listeners: Int?
  var fromDisk: Bool?
  var issue: String?
  var queue: [String]?
  var revision: String?
  let playing: Bool
  let position: Double
  let currentIndex: Int
  let gain: Double
  /// How loud the singer is at home. Homes that can't change it don't say.
  var voice: Double?
}

struct HomeError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

struct Login: Codable {
  let username: String
  let password: String
  var server: HomeSetup? = nil
  private static let key: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.lucaperullo.musyca",
    kSecAttrAccount as String: "iphone",
  ]

  static func forget() {
    try? FileManager.default.removeItem(at: URL.documentsDirectory.appendingPathComponent("Pairing.json"))
    #if targetEnvironment(macCatalyst)
    try? FileManager.default.removeItem(at: file)
    #else
    SecItemDelete(key as CFDictionary)
    #endif
  }

  static func load() -> Login? {
    #if targetEnvironment(macCatalyst)
    return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Login.self, from: $0) }
    #else
    var query = key
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data
    else { return nil }
    return try? JSONDecoder().decode(Login.self, from: data)
    #endif
  }

  #if targetEnvironment(macCatalyst)
  private static let file = URL.applicationSupportDirectory.appendingPathComponent("Home.json")
  func save() throws {
    let folder = Self.file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
  }
  #else
  func save() throws {
    let attributes: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(self),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let result = SecItemUpdate(Self.key as CFDictionary, attributes as CFDictionary)
    if result == errSecItemNotFound {
      let item = Self.key.merging(attributes) { _, value in value }
      let status = SecItemAdd(item as CFDictionary, nil)
      guard status == errSecSuccess else {
        throw HomeError("Cannot store login (\(status)).")
      }
    } else if result != errSecSuccess {
      throw HomeError("Cannot update login (\(result)).")
    }
  }
  #endif
}

final class HomeAPI: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  static let shared = HomeAPI()
  private let candidate: Login?
  init(candidate: Login? = nil) {
    self.candidate = candidate
    super.init()
  }
  private var account: Login? { candidate ?? Login.load() }
  private var pin: Data? {
    account?.server?.cert
  }
  /// The id the paired home announces itself with
  var pinnedID: String? { pin.map(NearbyHome.ident) }
  @discardableResult
  static func pair(_ login: Login) async throws -> Status {
    let probe = HomeAPI(candidate: login)
    defer { probe.session.invalidateAndCancel() }
    let result = try await probe.control("status")
    try login.save()
    return result
  }
  static let defaultHost = HomeRoute.name
  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.allowsCellularAccess = false
    config.urlCache = nil
    config.timeoutIntervalForResource = 300
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }()

  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust,
      let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
      let leaf = chain.first, let pin = self.pin, SecCertificateCopyData(leaf) as Data == pin
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    completionHandler(.useCredential, URLCredential(trust: trust))
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func request(_ path: String, timeout: Double = 5) throws -> URLRequest {
    guard let login = account else {
      throw HomeError("No home server is paired.")
    }
    let host = login.server?.host ?? HomeRoute.shared.address(UserDefaults.standard.string(forKey: "host") ?? Self.defaultHost)
    guard let url = URL(string: "https://\(host):\(login.server?.port ?? 4533)/\(path)")
    else { throw HomeError("Check the home server address.") }
    var request = URLRequest(url: url, timeoutInterval: timeout)
    let token = Data("\(login.username):\(login.password)".utf8).base64EncodedString()
    request.httpMethod = "POST"
    request.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
    return request
  }

  private func decode<T: Decodable>(_ result: (Data, URLResponse)) throws -> T {
    let (data, response) = result
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      let error = try? JSONDecoder().decode([String: String].self, from: data)
      throw HomeError(error?["error"] ?? "Home server unavailable.")
    }
    return try JSONDecoder().decode(T.self, from: data)
  }

  func hearts(_ changes: HeartUpdate) async throws -> HeartState {
    var req = try request("hearts", timeout: 7)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(changes)
    return try await decode(session.data(for: req))
  }

  enum JoinCode { case look, set(String), off }
  /// Whether new devices are asked for a code. Only a device with the home's own login may ask or change it.
  func joinCode(_ change: JoinCode = .look) async throws -> Bool {
    var req = try request("code", timeout: 7)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    switch change {
    case .look: break
    case .set(let code): req.httpBody = try JSONSerialization.data(withJSONObject: ["code": code])
    case .off: req.httpBody = Data(#"{"code":null}"#.utf8)
    }
    let answer: [String: Bool] = try await decode(session.data(for: req))
    return answer["set"] == true
  }

  func playlists(listener: String, changes: PlaylistChanges) async throws -> PlaylistAnswer {
    var req = try request("playlists", timeout: 10)
    req.setValue(listener, forHTTPHeaderField: "X-Listener")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(changes)
    return try await decode(session.data(for: req))
  }

  func artwork(_ id: String) async throws -> Data? {
    var req = try request("cover", timeout: 7)
    req.setValue(id, forHTTPHeaderField: "X-Song")
    let (data, response) = try await session.data(for: req)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4_000_000 else {
      return nil
    }
    return data
  }

  func songs() async throws -> [Track] {
    try await decode(session.data(for: request("songs", timeout: 4)))
  }

  struct CueMap: Codable {
    let words: [Word]
    let kind: String
    var plain: String? = nil
  }
  func cues(_ key: String) async throws -> CueMap? {
    var req = try request("cues", timeout: 5)
    req.setValue(key, forHTTPHeaderField: "X-Song")
    return try await decode(session.data(for: req))
  }

  func words(_ id: String) async throws -> [Word]? {
    var req = try request("lyrics")
    req.setValue(id, forHTTPHeaderField: "X-Song")
    return try await decode(session.data(for: req))
  }

  func upload(_ track: Track) async throws {
    var req = try request("upload", timeout: 90)
    req.setValue(
      track.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
      forHTTPHeaderField: "X-Filename")
    let answer: [String: String] = try await decode(session.upload(for: req, fromFile: track.url))
    guard answer["key"] == track.key else { throw HomeError("The upload did not match the song.") }
  }

  func trip(_ song: Track, rate: Int) async throws {
    var req = try request("trip",timeout:180)
    req.setValue(song.key,forHTTPHeaderField:"X-Song")
    req.setValue(String(rate),forHTTPHeaderField:"X-Quality")
    let (temp,response) = try await session.download(for:req)
    defer { try? FileManager.default.removeItem(at:temp) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.expectedContentLength > 0, TripQuality.free > 1_073_741_824,
      try Track.digest(temp) == http.value(forHTTPHeaderField:"X-Content-SHA256")
    else { throw HomeError("This song is not available offline yet.") }
    if !song.saved { try FileManager.default.moveItem(at:temp,to:song.tripURL) }
  }

  func download(_ track: Track) async throws {
    var req = try request("download", timeout: 90)
    req.setValue(track.remote, forHTTPHeaderField: "X-Song")
    let (file, response) = try await session.download(for: req)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      try track.key.hasPrefix("nd-") || Track.digest(file) == track.key
    else {
      throw HomeError("Could not verify the download.")
    }
    if !track.saved { try FileManager.default.moveItem(at: file, to: track.url) }
  }

  func control(_ action: String, _ parameters: [String: Any] = [:], patience: Double = 7) async throws -> Status {
    var req = try request("jukebox", timeout: action == "follow" ? 12 : patience)
    var data = parameters
    data["action"] = action
    req.httpBody = try JSONSerialization.data(withJSONObject: data)
    let sent = ProcessInfo.processInfo.systemUptime
    let watching = action == "follow" || action == "status"
    let host = req.url?.host ?? ""
    let response: (Data, URLResponse)
    do {
      response = try await session.data(for: req)
    } catch {
      if watching && !Task.isCancelled {
        HomeRoute.shared.result(host, connected: false)
      }
      throw error
    }
    if watching { HomeRoute.shared.result(host, connected: true) }
    var value: Status = try decode(response)
    let received = ProcessInfo.processInfo.systemUptime
    let network = max(0, received - sent - (value.processingMs ?? 0) / 1000)
    value.anchor = received - min(0.15, network / 2)
    return value
  }
}
