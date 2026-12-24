import Foundation

/// A home is reached at the address it was paired with, or where it announces itself.
final class HomeRoute: @unchecked Sendable {
  static let name = ""
  static let shared = HomeRoute()
  func address(_ preference: String) -> String { preference }
  func result(_ address: String, connected: Bool) {}
  func found(_ address: String) {}
}

@MainActor
final class HomeDiscovery {
  func search() {}
  func stop() {}
}
