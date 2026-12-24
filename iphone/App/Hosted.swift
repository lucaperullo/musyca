import SwiftUI

extension Library {
  var buffering: Bool { remoteTrack == nil ? player.buffering : status?.loading == true }
  func serverItems(_ input: [Track]) throws -> [[String: Any]] {
    try resolved(input).map { track in
      if track.video != nil {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(track))
        guard let song = object as? [String: Any] else { throw HomeError("Invalid song.") }
        return song
      }
      guard let id = track.remote else { throw HomeError("Wait for this song to upload first.") }
      return ["remote": id]
    }
  }

  func addToRoom(_ input: [Track], next: Bool = false) {
    do {
      let items = try serverItems(input)
      speakers.command(self, next ? "insert" : "add", ["tracks": items])
    } catch { problem = error.localizedDescription }
  }

  func playHosted(_ song: Track, group: [Track]? = nil) async {
    guard !commandBusy else { return }
    commandBusy = true
    defer { commandBusy = false }
    speakers.revision += 1
    do {
      let items = try serverItems(group ?? [song])
      let state = try await api.control(group == nil ? "now" : "set", ["tracks": items])
      player.stop()
      remoteTrack = nil
      follow(state)
    } catch { problem = error.localizedDescription }
  }

  func listenToRoom() async {
    let discovery = HomeDiscovery()
    defer { discovery.stop() }
    var cursor: Int64 = -1
    while !Task.isCancelled {
      guard let account = Login.load() else {
        try? await Task.sleep(for: .seconds(3))
        continue
      }
      if account.server == nil && cursor < 0 { discovery.search() }
      do {
        if online { await favourites.flush(self) }
        let state = try await api.control(
          "follow",
          [
            "sequence": cursor, "playing": speakers.snapshot?.playing ?? false,
            "heartVersion": favourites.watchRevision,
          ])
        try Task.checkCancellation()
        // Forgotten while the home answered
        guard Login.load() != nil else { continue }
        receiveSpeakerState(state)
        if favourites.revision < 0 {
          await favourites.flush(self)
          if favourites.revision < 0 { try await Task.sleep(for: .seconds(2)) }
        }
        cursor = speakers.snapshot?.sequence ?? -1
      } catch {
        if Task.isCancelled { return }
        lostSpeakerContact()
        cursor = -1
        try? await Task.sleep(for: .seconds(online ? 1 : 4))
      }
    }
  }

  func updateCues(_ version: Int64) {
    guard let song = remoteTrack, !song.episode, version > 0, version > sharedCueVersion, !readingCues else {
      return
    }
    readingCues = true
    cueTask = Task {
      defer { if !Task.isCancelled { readingCues = false } }
      do {
        let map = try await api.cues(song.id)
        try Task.checkCancellation()
        guard remoteTrack?.id == song.id else { return }
        if let map, map.kind == "instrumental" || map.plain?.isEmpty == false {
          matchingTask?.cancel()
          fetchingLyrics = false
          words = nil
          untimed = map.kind == "instrumental" ? "Instrumental" : map.plain
          song.cacheMap(map)
          usingSharedCues = true
          sharedCueVersion = version
          lyricFailure = nil
          return
        }
        guard let map, !map.words.isEmpty,
              map.words.allSatisfy({ $0.start.isFinite && $0.start >= 0 && $0.end.isFinite && $0.end > $0.start })
        else {
          fetchingLyrics = false
          sharedCueVersion = version
          lyricFailure = words == nil ? "Waiting for a reliable lyric match." : nil
          return
        }
        // Everyone uses the same server revision, even on a late join or seek.
        // Never splice a previous device transcript into the recording's timeline.
        matchingTask?.cancel()
        fetchingLyrics = false
        lyricFailure = nil
        usingSharedCues = true
        sharedCueVersion = version
        untimed = nil
        if words != map.words {
          words = map.words
          song.cacheMap(map)
        }
      } catch {
        if !Task.isCancelled, remoteTrack?.id == song.id, words == nil {
          lyricFailure = "Reconnecting to shared lyrics…"
        }
      }
    }
  }

  func remoteLyrics(_ song: Track) {
    matchingTask?.cancel()
    matching = false
    if song.episode {
      words = nil
      untimed = nil
      fetchingLyrics = false
      lyricFailure = "Episodes have no lyrics"
      return
    }
    lyricFailure = nil
    untimed = song.cachedText
    words = song.cachedSharedWords
    fetchingLyrics = words == nil
    if words == nil {
      matchingTask = Task {
        try? await Task.sleep(for: .seconds(9))
        guard !Task.isCancelled, remoteTrack?.id == song.id, !usingSharedCues else { return }
        fetchingLyrics = false
        lyricFailure = "Waiting for a reliable lyric match."
      }
    }
  }
}

struct RoomSearch: View {
  var local = false
  @ObservedObject var library: Library
  @Environment(\.dismiss) var dismiss
  @State private var term = ""
  @State private var found: [Track] = []
  @State private var busy = false
  @State private var failed = false
  var items: [Track] {
    let files = library.tracks.filter {
      (local ? $0.saved : $0.remote != nil)
        && (term.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(term))
    }
    return files + (term.isEmpty ? library.recent.filter { $0.video != nil } : found)
  }
  var body: some View {
    List {
      if busy { ProgressView() }
      if failed { Text("Search unavailable. Try again.") }
      ForEach(items) { song in
        Button {
          if local { library.player.enqueue(song, next: false) } else { library.addToRoom([song]) }
          dismiss()
        } label: {
          HStack {
            Cover(track: song, radius: 8).frame(width: 48, height: 48)
            VStack(alignment: .leading) {
              Text(song.title).font(.headline)
              Text(song.artist).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer()
            Image(systemName: "plus.circle.fill").foregroundStyle(.pink)
          }
        }.buttonStyle(.plain)
      }
    }.navigationTitle("Add to queue").searchable(text: $term, prompt: "YouTube Music or home files")
      .task(id: term) {
        found = []
        busy = false
        failed = false
        guard term.count > 1 else { return }
        do {
          try await Task.sleep(for: .milliseconds(240))
          busy = true
          let videos = try await Catalog.find(term)
          try Task.checkCancellation()
          found = videos.map(Track.online)
          busy = false
        } catch {
          if !Task.isCancelled {
            busy = false
            failed = true
          }
        }
      }
  }
}

struct ServerSave: View {
  @ObservedObject var room: Speakers
  let library: Library
  let song: Track
  var body: some View {
    if let id = song.video?.id, library.online, !library.localHostOnly {
      let state = room.snapshot
      if state?.saved?.contains(id) == true {
        Label("Saved on server", systemImage: "checkmark.icloud")
      } else if state?.saving?.contains(id) == true && library.favourites.contains(song) {
        Label("Saving favourite on server", systemImage: "heart.fill")
      } else {
        let pending = state?.saving?.contains(id) == true
        let progress = state?.downloading == id ? " · \(state?.progress ?? 0)%" : ""
        let save =
          state?.saveFailed?.contains(id) == true ? "Retry offline save" : "Save offline on server"
        Button(
          pending ? "Cancel offline save" + progress : save,
          systemImage: pending ? "xmark.circle" : "arrow.down.to.line.circle"
        ) {
          do {
            let items = try library.serverItems([song])
            room.command(library, pending ? "cancelSave" : "save", ["tracks": items])
          } catch { library.problem = error.localizedDescription }
        }.disabled(room.busy)
      }
    }
  }
}

extension Library {
  func syncHeartDownloads() async {
    guard !localHostOnly else { return }
    guard online, !syncingHearts else { return }
    syncingHearts = true
    defer { syncingHearts = false }
    do {
      var state: Status
      if let snapshot = speakers.snapshot {
        state = snapshot
      } else {
        state = try await api.control("status")
      }
      guard state.saved != nil else { return }
      for song in favourites.songs {
        guard online, !Task.isCancelled, (state.saving?.count ?? 0) < 50 else { return }
        guard let id = song.video?.id, favourites.contains(song),
          state.saved?.contains(id) != true,
          state.saving?.contains(id) != true,
          state.saveFailed?.contains(id) != true
        else { continue }
        state = try await api.control("save", ["tracks": try serverItems([song])])
        receiveSpeakerState(state)
      }
    } catch { notice = "Favourites waiting for server." }
  }
}

struct HeartDownloads: View {
  @ObservedObject var room: Speakers
  @ObservedObject var library: Library
  @ObservedObject var favourites: Favourites
  var body: some View {
    let ids = Set(favourites.songs.compactMap { $0.video?.id })
    let saved = ids.intersection(room.snapshot?.saved ?? [])
    let pending = ids.intersection(room.snapshot?.saving ?? [])
    let failed = ids.intersection(room.snapshot?.saveFailed ?? [])
    if !ids.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        Label(
          library.online
            ? "\(saved.count) of \(ids.count) saved on server"
            : "Favourites sync when you get home", systemImage: "externaldrive.fill"
        )
        .font(.subheadline.weight(.medium))
        if library.online && !pending.isEmpty {
          let current = room.snapshot?.downloading ?? ""
          let percent = ids.contains(current) ? " · \(room.snapshot?.progress ?? 0)%" : ""
          Text("Saving \(pending.count)" + percent).font(.caption.monospacedDigit())
        }
        if !failed.isEmpty {
          Text("\(failed.count) unavailable · Hold a song to retry").font(.caption)
        }
      }.foregroundStyle(.secondary).padding(.bottom, 12)
    }
  }
}
