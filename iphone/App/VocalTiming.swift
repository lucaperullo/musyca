import Foundation

extension Track {
  var automaticLyrics: URL {
    Self.directory.appendingPathComponent(key + ".auto-v1.json")
  }
}

extension Library {
  /// Timed lyrics from LRCLIB, kept once they are found.
  func startAutomaticLyrics(_ track: Track?, token: UInt64) {
    matchingTask?.cancel()
    fetchingLyrics = false
    lyricFailure = nil
    guard let song = track else { return }
    readLyrics(song)
    guard words == nil, untimed == nil else { return }
    if let data = try? Data(contentsOf: song.automaticLyrics), let saved = try? JSONDecoder().decode([Word].self, from: data) {
      words = saved
      return
    }
    guard UserDefaults.standard.object(forKey: "lyricsOnline") as? Bool ?? true else {
      lyricFailure = "Looking for lyrics online is off in Settings."
      return
    }
    fetchingLyrics = true
    let seconds = Int(song.seconds)
    let query = song.video ?? Video(
      id: song.key, title: song.title, artist: song.artist, art: nil, length: "\(seconds / 60):\(seconds % 60)")
    matchingTask = Task(priority: .utility) { [weak self] in
      guard let self else { return }
      defer { if !Task.isCancelled { self.fetchingLyrics = false } }
      do {
        let found = try await Catalog.lyrics(query)
        try Task.checkCancellation()
        guard self.current?.id == song.id else { return }
        guard !found.isEmpty else {
          self.lyricFailure = "No timed lyrics found for this song."
          return
        }
        self.words = found
        try? JSONEncoder().encode(found).write(to: song.automaticLyrics, options: .atomic)
      } catch {
        if !Task.isCancelled, self.current?.id == song.id { self.lyricFailure = "Lyrics are unavailable right now." }
      }
    }
  }
}
