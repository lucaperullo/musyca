#if DEBUG
  import AVFoundation
  import UIKit

  @MainActor
  enum PlaybackCheck {
    static let enabled = ProcessInfo.processInfo.environment["YM_DEVICE_CHECK"] == "timing"
    private static var started = false
    private static var active = false
    private static var file: FileHandle?
    private static var latestPosition = 0.0
    private static var lastTime = 0.0
    private static var latestSamples: Int64 = 0
    private static var lastWord = -1.0

    static func begin(_ library: Library) async -> Bool {
      guard enabled, !started else { return false }
      started = true
      let path = URL.cachesDirectory.appendingPathComponent("audio-check.tsv")
      do {
        try Data().write(
          to: path, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        file = try FileHandle(forWritingTo: path)
      } catch { return false }
      active = true
      log("begin", "\(Date().timeIntervalSince1970)")
      let fallback = Video(
        id: "ALsvdSA9tOU", title: "Viva La Vida", artist: "Coldplay", art: nil, length: "4:03")
      let song =
        (try? await Catalog.find("Coldplay Viva La Vida").first(where: { $0.id == fallback.id }
        ))
        ?? fallback
      await library.start(.online(song), in: [.online(song)])
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(70))
        if active && library.current?.video?.id == song.id { library.player.pause() }
        log("end")
        active = false
        try? file?.close()
        file = nil
      }
      return true
    }

    static func log(_ kind: String, _ fields: String = "") {
      guard active else { return }
      let app = UIApplication.shared
      let stamp = String(format: "%.4f", ProcessInfo.processInfo.systemUptime)
      let line =
        "\(stamp)\t\(kind)\t\(app.applicationState.rawValue)\t\(app.isProtectedDataAvailable ? 1:0)\t\(fields)\n"
      try? file?.write(contentsOf: Data(line.utf8))
    }

    static func event(_ event: EngineEvent, player: Player) {
      guard active else { return }
      if let state = event.state {
        log("offset", "\(player.lyricLatency)\t\(Date().timeIntervalSince1970)")
        let session = AVAudioSession.sharedInstance()
        log(
          state,
          "\(session.currentRoute.outputs.first?.portType.rawValue ?? "none")\t\(session.outputLatency)\t\(session.outputVolume)\t\(event.code ?? "")"
        )
      }
      guard let ms = event.position else { return }
      latestPosition = ms / 1000
      lastTime = ProcessInfo.processInfo.systemUptime
      latestSamples = event.samples ?? -1
      log("audio", "\(latestPosition)\t\(latestSamples)\t\(player.playing ? 1:0)")
    }

    static func cue(_ start: Double, position: Double) {
      guard active, start >= 0, start != lastWord else { return }
      lastWord = start
      let elapsed = ProcessInfo.processInfo.systemUptime - lastTime
      log("cue", "\(start)\t\(position)\t\(latestPosition)\t\(elapsed)\t\(latestSamples)")
    }
  }
#endif
