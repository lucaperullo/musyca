import Foundation
import Security

// A new trust anchor comes from a setup code, or from a home that was joined: see HomeNearby.swift.
struct HomeSetup: Codable {
  let name: String
  let host: String
  let port: Int
  let cert: Data
  let localOnly: Bool

  private struct Invitation: Decodable {
    let server: HomeSetup
    let password: String
  }

  static func read(_ code: String) throws -> Login {
    guard code.hasPrefix("home1."), code.utf8.count < 8192,
          let data = Data(base64Encoded: String(code.dropFirst(6))),
          let invitation = try? JSONDecoder().decode(Invitation.self, from: data)
    else { throw HomeError("Check the home setup code.") }
    let profile = invitation.server
    try profile.check(key: invitation.password)
    if let old = Login.load(), old.server?.cert != profile.cert {
      throw HomeError("This device is paired with another home.")
    }
    return Login(username:"iphone", password:invitation.password, server:profile)
  }

  /// The same rules for a code and for a home that lets this device in.
  func check(key: String) throws {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    let ip = parts.compactMap { UInt8($0) }
    guard ip.count == 4, host == ip.map({ String($0) }).joined(separator: "."),
          ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168),
          (1024...65535).contains(port), (1...48).contains(name.count),
          key.count >= 20, SecCertificateCreateWithData(nil, cert as CFData) != nil
    else { throw HomeError("Use a valid local network profile.") }
  }
}
