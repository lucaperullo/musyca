import CryptoKit
import Foundation
import Security

// Nothing of the interface here: the checks compile these on their own.

/// A home that says it is in this network. What it says is only a proposal: it is believed once its
/// certificate fits the id it announced.
struct NearbyHome: Equatable, Identifiable {
  static let service = "_musyca._tcp."
  let name: String
  let id: String
  /// A tap is enough. Otherwise the home wants its setup code.
  let open: Bool
  let host: String
  let port: Int

  /// The first 32 hex digits of the certificate's SHA-256.
  static func ident(_ cert: Data) -> String {
    String(SHA256.hash(data: cert).map { String(format: "%02x", $0) }.joined().prefix(32))
  }

  static func isPrivate(_ address: String) -> Bool {
    let ip = address.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
    return ip.count == 4 && address == ip.map { String($0) }.joined(separator: ".")
      && (ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168))
  }

  /// Nothing for an announcement that isn't one of a home.
  static func read(_ txt: [String: Data], host: String, port: Int) -> NearbyHome? {
    func value(_ key: String) -> String { txt[key].flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    let id = value("id"), name = value("n").trimmingCharacters(in: .whitespacesAndNewlines)
    guard value("v") == "1", id.count == 32, id.allSatisfy({ "0123456789abcdef".contains($0) }),
      (1...48).contains(name.count), isPrivate(host), (1024...65535).contains(port)
    else { return nil }
    return NearbyHome(name: name, id: id, open: value("join") == "open", host: host, port: port)
  }
}

/// Browses for homes. It has to be used on the main thread.
final class HomeBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  /// Every home in sight, by name
  var changed: (([NearbyHome]) -> Void)?
  /// One home just answered, also one that was known
  var found: ((NearbyHome) -> Void)?
  private var browser: NetServiceBrowser?
  private var services: [NetService] = []
  private var homes: [String: NearbyHome] = [:]
  private var answered = Set<String>()
  private var prune: Timer?

  /// Looks once more. What was known stays until this round has had its time.
  func look() {
    halt()
    answered = []
    let next = NetServiceBrowser()
    browser = next
    next.delegate = self
    next.searchForServices(ofType: NearbyHome.service, inDomain: "local.")
    prune = Timer.scheduledTimer(withTimeInterval: 7, repeats: false) { [weak self] _ in
      guard let self else { return }
      let gone = self.homes.keys.filter { !self.answered.contains($0) }
      guard !gone.isEmpty else { return }
      for name in gone { self.homes[name] = nil }
      self.tell()
    }
  }

  private func halt() {
    prune?.invalidate()
    browser?.delegate = nil
    browser?.stop()
    browser = nil
    for service in services {
      service.delegate = nil
      service.stop()
    }
    services = []
  }

  func stop() {
    halt()
    guard !homes.isEmpty else { return }
    homes = [:]
    tell()
  }

  private func tell() {
    var seen = Set<String>()
    changed?(homes.values.sorted { $0.name < $1.name }.filter { seen.insert($0.id).inserted })
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard browser === self.browser else { return }
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    guard browser === self.browser, homes.removeValue(forKey: service.name) != nil else { return }
    tell()
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard services.contains(sender), let data = sender.txtRecordData() else { return }
    let txt = NetService.dictionary(fromTXTRecord: data)
    let addresses = (sender.addresses ?? []).compactMap { data -> String? in
      var socket = sockaddr_in()
      guard data.count == MemoryLayout.size(ofValue: socket) else { return nil }
      _ = withUnsafeMutableBytes(of: &socket) { data.copyBytes(to: $0) }
      guard socket.sin_family == AF_INET else { return nil }
      var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &socket.sin_addr, &text, socklen_t(text.count)) != nil else { return nil }
      return String(cString: text)
    }
    guard let home = addresses.lazy.compactMap({ NearbyHome.read(txt, host: $0, port: sender.port) }).first else { return }
    answered.insert(sender.name)
    if homes[sender.name] != home {
      homes[sender.name] = home
      tell()
    }
    found?(home)
  }
}

/// Lets through only the certificate whose SHA-256 starts with the announced id.
final class HomePin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private let id: String
  private(set) var seen: Data?
  init(id: String) { self.id = id }

  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust,
      let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
      id.count == 32, NearbyHome.ident(SecCertificateCopyData(leaf) as Data) == id
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    seen = SecCertificateCopyData(leaf) as Data
    completionHandler(.useCredential, URLCredential(trust: trust))
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func session() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.allowsCellularAccess = false
    config.urlCache = nil
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }
}

/// The home wants its code first, or that one was wrong.
struct HomeAsks: LocalizedError {
  let errorDescription: String?
}

enum HomeJoin {
  private struct Answer: Decodable {
    let server: HomeSetup
    let password: String
  }

  /// A key of this device's own. Nothing is sent to a home whose certificate doesn't fit.
  static func join(_ home: NearbyHome, device: String, name: String, code: String? = nil) async throws -> (server: HomeSetup, key: String) {
    let pin = HomePin(id: home.id)
    let session = pin.session()
    defer { session.finishTasksAndInvalidate() }
    guard let url = URL(string: "https://\(home.host):\(home.port)/join") else { throw HomeError("Check the home server address.") }
    var request = URLRequest(url: url, timeoutInterval: 8)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    var guest = ["device": device, "name": name]
    guest["code"] = code
    request.httpBody = try JSONSerialization.data(withJSONObject: guest)
    let data: Data, response: URLResponse
    do { (data, response) = try await session.data(for: request) } catch {
      throw HomeError("\(home.name) didn’t answer as it should.")
    }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      let told = try? JSONDecoder().decode([String: String].self, from: data)
      if told?["ask"] == "code" { throw HomeAsks(errorDescription: told?["error"]) }
      throw HomeError(told?["error"] ?? "\(home.name) didn’t let this device in.")
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.server.cert == pin.seen
    else { throw HomeError("\(home.name) didn’t answer as it should.") }
    // The address this device found it at, whatever the home thinks its own is.
    let server = HomeSetup(
      name: answer.server.name, host: home.host, port: home.port, cert: answer.server.cert,
      localOnly: answer.server.localOnly)
    try server.check(key: answer.password)
    return (server, answer.password)
  }

  /// Made once per app install.
  static func device(_ store: UserDefaults = .standard) -> String {
    if let id = store.string(forKey: "homeDevice") { return id }
    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    store.set(id, forKey: "homeDevice")
    return id
  }
}

/// How often a home is offered by itself: once per start, three times in all.
struct HomeOffers {
  var store = UserDefaults.standard
  private(set) var thisStart = false

  mutating func quiet() { thisStart = true }

  mutating func take(_ id: String) -> Bool {
    var counts = store.dictionary(forKey: "homeOffers") as? [String: Int] ?? [:]
    guard !thisStart, counts[id, default: 0] < 3 else { return false }
    thisStart = true
    counts[id, default: 0] += 1
    store.set(counts, forKey: "homeOffers")
    return true
  }
}
