import Foundation
import SwiftUI

enum TripQuality {
  static func rate(free: Int64, seconds: Double) -> Int? {
    let budget = Double(free - 1_073_741_824) * 0.8
    for bitrate in [256, 160, 96] {
      if bitrate == 256 && free < 4_294_967_296 { continue }
      if bitrate == 160 && free < 2_147_483_648 { continue }
      if budget >= seconds * Double(bitrate) * 125 * 1.12 { return bitrate }
    }
    return nil
  }

  static var free: Int64 {
    let values = try? Track.directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
    return Int64(values?.volumeAvailableCapacity ?? 0)
  }
}

extension Library {
  func prepareTrip() {
    if tripRunning { stopTrip = true; tripStatus = "Stopping after this song…"; return }
    let songs = resolved(favourites.songs)
    guard online, !songs.isEmpty else {
      tripStatus = online ? "Heart some songs first" : "Connect to your home first"
      return
    }
    stopTrip = false
    tripRunning = true
    tripStatus = "Checking available space…"
    Task {
      var seconds = songs.filter { !$0.saved }.reduce(0.0) { $0 + max(30,$1.seconds) }
      var count = 0
      var unavailable = 0
      var reason = ""
      for (i,song) in songs.enumerated() {
        if stopTrip { reason = " · stopped"; break }
        do {
          if !song.saved {
            guard let rate = TripQuality.rate(free: TripQuality.free,seconds: seconds) else {
              reason = " · low space"; break
            }
            seconds -= max(30,song.seconds)
            tripStatus = "Saving \(i+1) of \(songs.count) · \(rate) kbps"
            try await api.trip(song,rate:rate)
          }
          count += 1
          if let map = try? await api.cues(song.id) { song.cacheMap(map) }
        } catch { unavailable += 1 }
      }
      if unavailable > 0 { reason += " · \(unavailable) unavailable" }
      tripStatus = "\(count) of \(songs.count) on \(Output.phone.rawValue)\(reason)"
      tripRunning = false
    }
  }
}
