import SwiftUI

enum RepeatMode: String, CaseIterable {
  case off = "Off"
  case queue = "Queue"
  case song = "Song"
  var symbol: String { self == .song ? "repeat.1" : "repeat" }
}

enum SleepMode: Equatable {
  case off, afterSong
  case until(Date)
}

extension Player {
  func cycleRepeat() {
    switch repeatMode {
    case .off: repeatMode = .queue
    case .queue: repeatMode = .song
    case .song: repeatMode = .off
    }
  }

  func setSleep(_ mode: SleepMode) {
    sleepTask?.cancel()
    sleepTask = nil
    sleepMode = mode
    if mode == .afterSong { practice(nil) }
    guard case .until(let date) = mode else { return }
    sleepTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
      guard let self, self.sleepMode == mode else { return }
      self.setSleep(.off)
      self.practice(nil)
      self.pause()
    }
  }

  func practice(_ interval: Range<Double>?) {
    practiceTask?.cancel()
    practiceTask = nil
    if practiceLine != interval { practiceLine = interval }
    guard let interval else { return }
    if sleepMode == .afterSong { setSleep(.off) }
    seek(interval.lowerBound)
    if !playing { toggle() }
    practiceTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.practiceLine == interval else { return }
        let left = interval.upperBound - self.position
        if self.playing && !self.buffering && left <= 0.015 { self.seek(interval.lowerBound) }
        do {
          try await Task.sleep(for: .seconds(self.playing ? min(0.35, max(0.025, left)) : 0.4))
        } catch { return }
      }
    }
  }

  func enqueue(_ track: Track, next: Bool) {
    guard !queue.isEmpty, current != nil else {
      play(track, in: [track])
      return
    }
    if television != nil && track.video == nil { return refuseFile() }
    var ordered = queue
    if let old = ordered.indices.first(where: { $0 > index && ordered[$0].id == track.id }) {
      ordered.remove(at: old)
    }
    ordered.insert(track, at: next ? index + 1 : ordered.endIndex)
    // At the end a TV takes it as it is. Any other change reaches it with the next song.
    if !next && ordered.count > queue.count, let id = track.video?.id { tell(session?.add(id)) }
    queue = ordered
    notifyQueue(next ? "Playing next" : "Added to queue")
  }
  func removeUpcoming(_ position: Int) {
    guard position > index && queue.indices.contains(position) else { return }
    queue.remove(at: position)
  }
  func shuffleUpcoming() {
    guard queue.count > index + 2 else { return }
    var ordered = Array(queue[(index + 1)...])
    ordered.shuffle()
    if ordered.first == queue[index + 1] { ordered.swapAt(0, 1) }
    queue.replaceSubrange((index + 1)..., with: ordered)
  }
  func clearUpcoming() {
    guard queue.count > index + 1 else { return }
    queue.removeSubrange((index + 1)...)
  }
  func notifyQueue(_ message: String) {
    if message.lowercased().contains("offline") && !allows("offlineNotices") { return }
    show(MusicNotice(title: message, icon: "music.note.list"))
  }
  func allows(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
  func dismissNotice() {
    noticeTask?.cancel()
    musicNotice = nil
  }
  func show(_ item: MusicNotice) {
    noticeTask?.cancel()
    musicNotice = item
    noticeTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(item.run == nil && item.icon != MusicNotice.warning ? 3100 : 4900)) } catch {
        return
      }
      self?.musicNotice = nil
    }
  }

}

struct QueueActions: View {
  let track: Track
  let library: Library
  var body: some View {
    if library.online && (track.video != nil || track.remote != nil) {
      ServerSave(room: library.speakers, library: library, song: track)
      Button("Add to home queue", systemImage: "hifispeaker.2") { library.addToRoom([track]) }
      Button("Play next at home", systemImage: "text.line.first.and.arrowtriangle.forward") {
        library.addToRoom([track], next: true)
      }
    }
    Button("Add to Playlist", systemImage: "text.badge.plus") {
      library.playlists.sheet = .choose(track)
    }
    if library.remoteTrack == nil && (track.video != nil || track.saved)
      && library.player.current != nil
    {
      Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        library.player.enqueue(track, next: true)
      }
      Button("Add to End", systemImage: "text.line.last.and.arrowtriangle.forward") {
        library.player.enqueue(track, next: false)
      }
    }
    DislikeActions(song: track, library: library)
  }
}

struct SleepControl: View {
  @ObservedObject var player: Player
  @State private var custom = false
  @State private var minutes = 25
  var body: some View {
    Menu {
      Button("End of Song", systemImage: "music.note") { player.setSleep(.afterSong) }
      ForEach([10, 15, 30, 45, 60], id: \.self) { m in
        Button("\(m) minutes") {
          player.setSleep(.until(Date().addingTimeInterval(Double(m * 60))))
        }
      }
      Button("Custom…", systemImage: "clock") { custom = true }
      if player.sleepMode != .off {
        Button("Cancel Timer", systemImage: "xmark.circle", role: .destructive) {
          player.setSleep(.off)
        }
      }
    } label: {
      VStack(spacing: 2) {
        Image(systemName: player.sleepMode == .off ? "moon" : "moon.fill").font(
          .body.weight(.medium))
        if case .until(let due) = player.sleepMode {
          Text(timerInterval: Date()...max(Date(), due), countsDown: true, showsHours: true)
            .monospacedDigit().font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(
              0.7
            )
            .multilineTextAlignment(.center)
        } else if player.sleepMode == .afterSong {
          Text("End").font(.caption2)
        }
      }.frame(width: 44, height: 48).contentShape(.rect).foregroundStyle(
        .white.opacity(player.sleepMode == .off ? 0.68 : 1))
    }.buttonStyle(.plain)
      .accessibilityLabel("Sleep timer")
      .sheet(isPresented: $custom) {
        VStack {
          Text("Sleep timer").font(.title2.bold()).padding(.top, 22)
          Picker("Minutes", selection: $minutes) {
            ForEach(1...180, id: \.self) { m in Text("\(m) min").tag(m) }
          }.pickerStyle(.wheel)
          Button("Start timer") {
            player.setSleep(.until(Date().addingTimeInterval(Double(minutes * 60))))
            custom = false
          }
          .font(.headline).buttonStyle(.borderedProminent).tint(.pink)
        }.presentationDetents([.height(345)]).presentationDragIndicator(.visible)
      }
  }
}

struct LyricFinder: View {
  let lines: [[Word]]
  let go: (Double) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @FocusState private var focus: Bool
  var body: some View {
    NavigationStack {
      let matches = lines.indices.filter {
        query.isEmpty
          || lines[$0].map(\.text).joined(separator: " ").localizedStandardContains(query)
      }
      List(matches, id: \.self) { idx in
        let text = lines[idx].map(\.text).joined(separator: " ")
        if let start = lines[idx].first?.start {
          Button {
            go(start)
            dismiss()
          } label: {
            HStack(spacing: 14) {
              Text(String(format: "%d:%02d", Int(start) / 60, Int(start) % 60))
                .font(.caption.monospacedDigit()).foregroundStyle(.pink)
              Text(text).font(.body.weight(.medium)).multilineTextAlignment(.leading)
              Spacer(minLength: 0)
            }.contentShape(.rect).padding(.vertical, 5)
          }.buttonStyle(.plain)
        }
      }.responsiveScroll().listStyle(.plain)
        .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle("Find a line").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { dismiss() } }
        .searchable(
          text: $query, placement: .navigationBarDrawer(displayMode: .always),
          prompt: "Search lyrics"
        )
        .searchFocused($focus)
        .onAppear { focus = true }
    }
  }
}
