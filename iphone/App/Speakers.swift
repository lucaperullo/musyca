import SwiftUI

@MainActor
final class Speakers: ObservableObject {
  @Published var snapshot: Status?
  var elapsed: Double { snapshot?.elapsed ?? 0 }
  @Published var issue: String?
  @Published var busy = false
  var revision = 0
  func items(_ library: Library) -> [Track] {
    if let tracks = snapshot?.tracks { return library.resolved(tracks) }
    let tracks = Dictionary(
      library.tracks.compactMap { song in song.remote.map { ($0, song) } },
      uniquingKeysWith: { a, _ in a })
    return (snapshot?.queue ?? []).map {
      tracks[$0]
        ?? Track(
          key: "nd-" + $0, remote: $0, title: "Library updating…", artist: "Home server",
          ext: "mp3", seconds: 0)
    }
  }
  func current(_ library: Library) -> Track? {
    let queue = items(library)
    let i = snapshot?.currentIndex ?? -1
    return queue.indices.contains(i) ? queue[i] : nil
  }
  func command(_ library: Library, _ name: String, _ args: [String: Any] = [:]) {
    guard !busy else { return }
    busy = true
    revision += 1
    Task {
      defer { busy = false }
      do {
        library.receiveSpeakerState(try await library.api.control(name, args))
        if name == "save" { library.player.notifyQueue("Saving offline at home") }
        if name == "cancelSave" { library.player.notifyQueue("Offline save cancelled") }
        if name == "add" || name == "insert" {
          library.player.notifyQueue(
            name == "add" ? "Added at home" : "Playing next at home")
        }
      } catch {
        issue = error.localizedDescription
      }
    }
  }
}

struct SpeakerCard: View {
  @ObservedObject var library: Library
  @ObservedObject var room: Speakers
  @ObservedObject var player: Player
  @State private var open = false
  /// What plays here while the home is silent: a tap takes it there
  private var mine: Track? {
    guard library.remoteTrack == nil, room.snapshot?.playing != true, let song = player.current,
      library.homeCanPlay(library.resolved([song])[0])
    else { return nil }
    return song
  }
  var body: some View {
    HStack(spacing: 12) {
      Button {
        open = true
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "waveform").font(.title2).foregroundStyle(.mint)
          VStack(alignment: .leading, spacing: 3) {
            Text(mine == nil ? room.current(library)?.title ?? Output.houseSpeakers : Output.houseSpeakers).font(
              .subheadline.weight(.semibold))
            Text(
              mine != nil
                ? "Go on with “\(mine?.title ?? "")” there"
                : room.current(library) == nil
                ? "Shared queue · Add songs"
                : "\(Output.house) · "
                  + (room.snapshot?.loading == true
                    ? "Loading" : (room.snapshot?.playing == true ? "Playing" : "Paused"))
                  + " · \(room.snapshot?.queue?.count ?? 0) in queue"
            ).font(.caption).foregroundStyle(.secondary)
          }.lineLimit(1)
          Spacer(minLength: 0)
        }.contentShape(.rect)
      }.buttonStyle(.plain)
      if mine != nil {
        Button("Play there", systemImage: "play.fill") { Task { await library.playThere() } }
          .disabled(library.commandBusy)
      } else if let s = room.snapshot, room.current(library) != nil {
        Button(
          s.playing ? "Pause speakers" : "Play speakers",
          systemImage: s.playing ? "pause.fill" : "play.fill"
        ) {
          room.command(library, s.playing ? "stop" : "start")
        }.disabled(room.busy)
      }
      Button("Shared queue and volume", systemImage: "slider.horizontal.3") { open = true }
    }.labelStyle(.iconOnly).padding(.horizontal, 16).frame(minHeight: 60)
      .background(.primary.opacity(0.07), in: .rect(cornerRadius: 19))
      .sheet(isPresented: $open) { SpeakerRoom(library: library, room: room) }
      .alert(
        "Home speakers",
        isPresented: Binding(get: { room.issue != nil && !open }, set: { _ in room.issue = nil })
      ) {
        Button("OK") {}
      } message: {
        Text(room.issue ?? "")
      }
  }
}

struct SpeakerRoom: View {
  @ObservedObject var library: Library
  @ObservedObject var room: Speakers
  @Environment(\.dismiss) var dismiss
  @State var level: Double?
  @State var scrub: Double?
  @State var target: Status?
  private func stamp(_ value: Double) -> String {
    let t = max(0, Int(value))
    return String(format: "%d:%02d", t / 60, t % 60)
  }
  private func transport(_ state: Status, _ song: Track) -> some View {
    Section {
      VStack(spacing: 8) {
        Cover(track: song, radius: 14).frame(width: 110, height: 110)
        Text(song.title).font(.title3.bold())
        Text(song.artist).foregroundStyle(.secondary)
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
          Slider(
            value: Binding(
              get: { scrub ?? min(max(1, song.seconds), max(0, room.elapsed)) },
              set: { scrub = $0 }), in: 0...max(1, song.seconds),
            onEditingChanged: { editing in
              if editing {
                target = state
              } else if let x = scrub, let start = target {
                room.command(
                  library, "skip",
                  [
                    "index": start.currentIndex, "expected": start.currentIndex,
                    "offset": Int(x), "revision": start.revision ?? "",
                  ])
                scrub = nil
                target = nil
              }
            }
          ).accessibilityLabel("Speaker position")
          Text(
            stamp(scrub ?? room.elapsed) + " / " + stamp(song.seconds)
          ).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        HStack(spacing: 42) {
          Button("Previous", systemImage: "backward.fill") {
            room.command(library, "previous")
          }
          Button(
            state.playing ? "Pause" : "Play",
            systemImage: state.playing ? "pause.circle.fill" : "play.circle.fill"
          ) { room.command(library, state.playing ? "stop" : "start") }.font(
            .system(size: 58))
          Button("Next", systemImage: "forward.fill") { room.command(library, "next") }
        }.font(.title2).labelStyle(.iconOnly).buttonStyle(.plain).disabled(room.busy)
      }.multilineTextAlignment(.center)
    }
  }
  private func volume(_ state: Status) -> some View {
    Section {
      HStack {
        Image(systemName: "speaker.fill")
        Slider(
          value: Binding(get: { level ?? state.gain }, set: { level = $0 }), in: 0...1,
          onEditingChanged: { editing in
            if !editing, let v = level {
              room.command(library, "setGain", ["gain": v])
              level = nil
            }
          }
        ).accessibilityLabel("Home volume")
        Text((level ?? state.gain).formatted(.percent.precision(.fractionLength(0)))).font(
          .caption.monospacedDigit())
      }
    }
  }
  private func queue(_ state: Status) -> some View {
    Section {
      QueueStack(
        library: library, player: library.player, room: room, shared: true, immersive: false
      )
      .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }
  }
  var body: some View {
    NavigationStack {
      List {
        if let message = room.issue ?? room.snapshot?.issue {
          Button(message) { room.issue = nil }.foregroundStyle(.pink)
        }
        if let state = room.snapshot {
          if let song = room.current(library) {
            if library.route == .phone {
              Button("Follow server in Now Playing", systemImage: "hifispeaker.2.fill") {
                Task { await library.followHome() }
              }
            }
            transport(state, song)
          }
          if let item = room.current(library), item.video != nil {
            Section {
              ServerSave(room: room, library: library, song: item)
              if let pending = state.saving, !pending.isEmpty {
                ProgressView(value: Double(state.progress ?? 0), total: 100) {
                  Text("Saving on server · " + String(pending.count) + " remaining")
                }
              }
            } footer: {
              Text(
                "Songs played all the way through are kept automatically. A manual save continues if you skip or close the app."
              )
            }
          }
          volume(state)
          queue(state)
        } else {
          ProgressView("Connecting to your home…")
        }
      }.responsiveScroll().navigationTitle("Home speakers").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { dismiss() } }
        .overlay(alignment: .top) { NoticeLayer(player: library.player) }

    }
  }
}
