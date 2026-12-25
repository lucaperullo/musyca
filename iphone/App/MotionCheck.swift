#if DEVICE_METRICS
  import UIKit

  @MainActor
  final class MotionCheck: NSObject {
    static let enabled = ProcessInfo.processInfo.environment["YM_DEVICE_CHECK"] == "frames"
    static let shared = MotionCheck()
    static let panel = Notification.Name("YMusicMeasurePanel")
    private var running = false
    private var phase = "setup"
    private var log: [String] = []
    private var views: [(String, String, Double)] = []
    private var last: Double = 0
    private var target: Double = 0
    private weak var library: Library?
    private var frames: [(String, Double, Double, Double, Double, Int)] = []
    private func note(_ text: String) {
      log.append("\(CACurrentMediaTime())\t\(text)")
    }
    func frame(_ update: UIUpdateInfo) {
      guard running, phase != "setup", let library else { return }
      let t = update.modelTime
      if last > 0 {
        frames.append((phase, t, t - last, t - target, library.elapsed, library.playing ? 1 : 0))
      }
      last = t
      target = t + 1 / Double(DisplayPacing.shared.maximum)
    }
    func view(_ key: String) {
      guard running, phase != "setup" else { return }
      views.append((key, phase, CACurrentMediaTime()))
    }
    private func panel(_ value: String) {
      NotificationCenter.default.post(name: Self.panel, object: value)
    }
    private func wait(_ seconds: Double) async throws {
      try await Task.sleep(for: .seconds(seconds))
      guard library?.current?.video?.id == "gm-Y9idMMQ4",
        UIApplication.shared.applicationState == .active
      else { throw CancellationError() }
    }
    private func save() {
      var report = log.joined(separator: "\n") + "\n"
      for (p, t, d, g, position, playing) in frames {
        report.append("\(p)\t\(t)\t\(d)\t\(g)\t\(position)\t\(playing)\n")
      }
      for (key, phase, t) in views { report.append("view\t\(key)\t\(phase)\t\(t)\n") }
      try? Data(report.utf8).write(
        to: URL.cachesDirectory.appendingPathComponent("display-check.tsv"), options: .atomic)
    }
    func run(_ library: Library, expanded: Binding<Bool>) async {
      guard Self.enabled, !running else { return }
      running = true
      self.library = library
      let song = Video(
        id: "gm-Y9idMMQ4", title: "The Scientist", artist: "Coldplay", art: nil, length: "5:10")
      let track =
        (try? await Catalog.find("Coldplay The Scientist").first(where: { $0.id == song.id }))
        ?? song
      let rest = library.favourites.songs.compactMap(\.video).filter { $0.id != track.id }
      await library.start(.online(track), in: ([track] + rest).map(Track.online))
      expanded.wrappedValue = true
      defer {
        running = false
        if library.current?.video?.id == song.id { library.player.pause() }
        save()
        frames.removeAll()
        views.removeAll()
      }
      do {
        let deadline = CACurrentMediaTime() + 45
        while library.player.elapsed < 0.7 && CACurrentMediaTime() < deadline {
          try await wait(0.2)
        }
        guard library.player.elapsed > 0 else {
          note("startup-failed")
          return
        }
        note(
          "screen\t\(DisplayPacing.shared.maximum)\tlowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)\tthermal=\(ProcessInfo.processInfo.thermalState.rawValue)"
        )
        phase = "warmup"
        for mode in ["queue", "lyrics", "artwork"] {
          panel(mode)
          try await wait(0.6)
        }
        for _ in 0..<4 {
          phase = "collapse"
          expanded.wrappedValue = false
          try await wait(0.56)
          phase = "expand"
          expanded.wrappedValue = true
          try await wait(0.56)
        }
        for _ in 0..<6 {
          for mode in ["queue", "lyrics", "artwork"] {
            phase = mode
            panel(mode)
            try await wait(0.57)
          }
        }
        phase = "intro"
        panel("lyrics")
        while library.elapsed < 30 && CACurrentMediaTime() < deadline + 32 { try await wait(0.25) }
        phase = "singing"
        note("vocal-start\t\(library.elapsed)\t\(library.matching)")
        try await wait(18)
        note("vocal-end\t\(library.elapsed)\t\(library.words?.filter{$0.matched==true}.count ?? 0)")
        phase = "done"
      } catch { note("interrupted") }
    }
  }
  import SwiftUI
#endif
