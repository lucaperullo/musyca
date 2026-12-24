import Foundation

// Nothing of the interface here: the checks compile these on their own.

/// One time a song was heard. It stays on this device.
struct Play: Codable, Equatable {
  let key: String
  /// Seconds since 1970
  let at: Double
  let done: Bool
  /// Kept for songs that aren't in the library
  var song: Track?

  static let limit = 2000

  /// What counts as heard before there was a history: the recent songs, one hour apart.
  static func start(from recent: [Track], now: Date, library: Set<String>) -> [Play] {
    recent.filter { !$0.episode }.enumerated().map { i, song in
      Play(
        key: song.id, at: now.timeIntervalSince1970 - Double(i) * 3600, done: true,
        song: library.contains(song.id) ? nil : song)
    }
  }
}

/// Listens along with the player, to say what of a song was heard once it ends or is left.
struct Ear {
  private(set) var song: Track?
  private var heard = 0.0
  private var far = 0.0
  private var length = 0.0
  private var last: (position: Double, time: Double)?

  mutating func start(_ next: Track) {
    self = Ear()
    song = next
  }

  /// Only time that really passed counts, so a jump ahead is nothing heard.
  mutating func hear(_ position: Double, of duration: Double, playing: Bool, time: Double) {
    guard song != nil else { return }
    if duration > 0 { length = duration }
    guard playing else {
      last = nil
      return
    }
    if let last {
      let step = position - last.position
      if step > 0 && step <= time - last.time + 1.5 {
        heard += step
        far = max(far, position)
      }
    }
    last = (position, time)
  }

  /// The song ended or was left. Nothing when less than 30 s and less than half of it was heard.
  mutating func finish(at: Date) -> Play? {
    guard let song else { return nil }
    let whole = length > 0 ? length : song.seconds
    let counts = !song.episode && (heard >= 30 || (whole > 0 && heard >= whole / 2))
    let done = whole > 0 && far >= whole * 0.85
    start(song)
    return counts ? Play(key: song.id, at: at.timeIntervalSince1970, done: done, song: song) : nil
  }
}
