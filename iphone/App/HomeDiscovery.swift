import Foundation

/// A home is reached only at the address in its setup code. Nothing is looked for on the network.
final class HomeRoute: @unchecked Sendable {
  static let name = ""
  static let shared = HomeRoute()
  func address(_ preference: String) -> String { preference }
  func result(_ address: String, connected: Bool) {}
}

@MainActor
final class HomeDiscovery {
  func search() {}
  func stop() {}
}
