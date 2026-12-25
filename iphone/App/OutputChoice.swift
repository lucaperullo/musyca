import Foundation

/// Where newly picked music plays. The home's speakers are the first choice, unless there is a reason to stay here.
// Nothing of the interface here: the checks compile this on its own.
struct OutputChoice: Equatable {
  /// This device was picked as the output by hand, rather than by a home that came by
  var byHand = false
  /// When music was last heard on this device, in seconds of uptime
  var heard = -Double.infinity
  /// That long after the last sound here, a choice made by hand counts no more
  static let patience: Double = 1800

  struct Moment {
    /// This device is the output
    var here: Bool
    /// The home answers
    var online: Bool
    /// The home plays something right now
    var homePlays: Bool
    var playsHere: Bool
    /// Headphones or a car: the music is meant for one person
    var personal: Bool
    var now: Double
  }

  func goesHome(_ moment: Moment) -> Bool {
    guard moment.online else { return false }
    guard moment.here else { return true }
    if moment.homePlays || moment.personal { return false }
    return !(byHand && (moment.playsHere || moment.now - heard < Self.patience))
  }
}
