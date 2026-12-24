import AVFoundation
import Foundation
import Network

struct EngineEvent: Decodable, Sendable {
  let state: String?
  let playing: Bool?
  let position: Double?
  let duration: Double?
  let code: String?
  let message: String?
  let samples: Int64?
}

@MainActor
final class OnlineAudio {
  private static weak var current: OnlineAudio?
  private(set) var generation: UInt64 = 0
  private var deadline: Task<Void, Never>?
  private var onEvent: ((EngineEvent) -> Void)?

  private static var warmed = false

  /// Asks ahead for the song that probably follows, so YouTube's wait passes while another plays.
  static func next(_ video: String) {
    open()
    ym_next(video)
  }
  /// Someone is looking for a song: starting the engine now saves them that part. Once.
  static func warm() {
    guard !warmed else { return }
    warmed = true
    open()
    ym_next(nil)
  }

  private static var asked: [String: Double] = [:]
  private static let line: NWPathMonitor = {
    let monitor = NWPathMonitor()
    monitor.start(queue: .global(qos: .utility))
    return monitor
  }()
  /// Whether songs play on this device at all, and not at home
  static var plays: () -> Bool = { true }
  /// A chosen song is on its way: nothing else is asked for meanwhile
  private static var starting = false
  /// Songs on the page that may be chosen next. Asked for now, they start at once when they are.
  static func likely(_ videos: [Video]) {
    guard !videos.isEmpty, !starting, plays() else { return }
    let now = ProcessInfo.processInfo.systemUptime
    asked = asked.filter { now - $0.value < 150 }
    // Fewer where data costs
    let most = line.currentPath.isConstrained ? 0 : line.currentPath.isExpensive ? 2 : 4
    for video in videos.prefix(most) where asked[video.id] == nil && asked.count < 12 {
      asked[video.id] = now
      next(video.id)
    }
  }

  private static func open() {
    ym_open(URL.cachesDirectory.appendingPathComponent("YMusicV4").path) { token, value in
      guard let value,
        let result = try? JSONDecoder().decode(
          EngineEvent.self, from: Data(String(cString: value).utf8))
      else { return }
      Task { @MainActor in
        guard let owner = OnlineAudio.current, owner.generation == token else { return }
        if result.state == "ready" || result.state == "error" { OnlineAudio.starting = false }
        if result.state == "ready" || result.state == "error" || (result.position ?? 0) > 0 {
          owner.deadline?.cancel()
        }
        owner.onEvent?(result)
      }
    }
  }

  func load(_ video: Video, event: @escaping (EngineEvent) -> Void) {
    Self.current = self
    Self.open()
    generation &+= 1
    onEvent = event
    Self.starting = true
    ym_load(generation, video.id)
    deadline?.cancel()
    deadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(55)) } catch { return }
      guard let self else { return }
      self.onEvent?(
        EngineEvent(
          state: "error", playing: false, position: nil, duration: nil, code: nil,
          message: "Playback timed out. Check your connection and tap play to retry.", samples: nil)
      )
      self.stop()
    }
  }

  func play() { ym_play(generation) }
  func pause() { ym_pause(generation) }
  func seek(_ value: Double) { ym_seek(generation, Int64(max(0, value) * 1000)) }
  func stop() {
    deadline?.cancel()
    if onEvent != nil {
      ym_stop(generation)
      Self.starting = false
    }
    generation &+= 1
    onEvent = nil
  }
}
