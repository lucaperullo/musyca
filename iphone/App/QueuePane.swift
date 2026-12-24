import SwiftUI

struct QueuePane: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  let visible: Bool
  var body: some View {
    ScrollView {
      QueueStack(
        library: library, player: player, room: library.speakers,
        shared: library.remoteTrack != nil, immersive: true
      )
      .padding(.top, 13).padding(.bottom, 24)
    }
    .responsiveScroll().scrollIndicators(.hidden)
    .mask(
      LinearGradient(
        stops: [.init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
        startPoint: .top, endPoint: .bottom)
    )
    .accessibilityHidden(!visible)
  }
}

struct QueueStack: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @ObservedObject var room: Speakers
  let shared: Bool
  let immersive: Bool
  @State private var history = false
  @State private var adding = false
  @State private var confirming = false
  @Environment(\.accessibilityReduceMotion) var reduced
  private var foreground: Color { immersive ? .white : .primary }
  private var dim: Color { immersive ? .white.opacity(0.72) : .secondary }
  private var current: Int { shared ? (room.snapshot?.currentIndex ?? 0) : player.index }
  private var items: [Track] { shared ? room.items(library) : player.queue }
  private func duration(_ time: Double) -> String {
    let t = max(0, Int(time))
    return t == 0 ? "" : clockText(time)
  }
  private func total(_ songs: [Track], _ indices: [Int]) -> String {
    let min = Int(indices.reduce(0.0) { $0 + songs[$1].seconds } / 60)
    let count = indices.count == 1 ? "1 song" : "\(indices.count) songs"
    return count + (min > 59 ? "  ·  \(min / 60)h \(min % 60)m" : min > 0 ? "  ·  \(min) min" : "")
  }
  private func readiness(_ list: [Track], _ upcoming: [Int]) -> some View {
    let next = upcoming.prefix(3).map { list[$0] }
    let ready = next.map { song -> Bool in
      guard let id = song.video?.id else { return true }
      return room.snapshot?.saved?.contains(id) == true ||
        room.snapshot?.buffered?.contains(id) == true
    }
    let count = ready.filter { $0 }.count
    return HStack(spacing: 8) {
      HStack(spacing: 3) {
        ForEach(ready.indices, id: \.self) { i in
          Capsule().fill(ready[i] ? Color.mint : foreground.opacity(0.20))
            .frame(width: 14, height: 5)
        }
      }.accessibilityHidden(true)
      Text(count == ready.count
        ? (count == 1 ? "Next song ready" : "Next \(count) songs ready")
        : "\(count) of \(ready.count) ready")
        .font(.caption.weight(.medium)).foregroundStyle(dim)
    }
    .help("Songs on disk can play without a live stream. Skipping clears temporary copies.")
  }
  private func send(_ action: String, _ args: [String: Any] = [:]) {
    var params = args
    params["expected"] = current
    params["revision"] = room.snapshot?.revision ?? ""
    room.command(library, action, params)
  }
  private func move(_ from: Int, _ to: Int) {
    guard from > current, to > current, items.indices.contains(from), items.indices.contains(to)
    else { return }
    if shared {
      send("move", ["index": from, "to": to])
    } else {
      var q = player.queue
      q.insert(q.remove(at: from), at: to)
      player.queue = q
    }
  }
  private func select(_ idx: Int) {
    if shared { send("select", ["index": idx]) } else { player.jump(to: idx) }
  }
  @ViewBuilder private func actions(_ i: Int, _ song: Track) -> some View {
    if i > current {
      if i > current + 1 {
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
          move(i, current + 1)
        }
        Button("Move Up", systemImage: "arrow.up") { move(i, i - 1) }
      }
      if i + 1 < items.count { Button("Move Down", systemImage: "arrow.down") { move(i, i + 1) } }
    }
    Button("Add to Playlist", systemImage: "text.badge.plus") {
      library.playlists.sheet = .choose(song)
    }
    ServerSave(room: room, library: library, song: song)
    if i > current {
      Button("Remove from Queue", systemImage: "minus.circle", role: .destructive) {
        if shared { send("remove", ["index": i]) } else { player.removeUpcoming(i) }
      }
    }
  }
  private func row(_ song: Track, index: Int, first: Bool) -> some View {
    HStack(spacing: 0) {
      Button {
        select(index)
      } label: {
        HStack(spacing: 12) {
          Cover(track: song, radius: first ? 12 : 10).frame(
            width: first ? 52 : 44, height: first ? 52 : 44
          )
          .shadow(color: .black.opacity(first ? 0.18 : 0), radius: 5, y: 2)
          VStack(alignment: .leading, spacing: 4) {
            Text(song.title).font(.system(size: 16, weight: first ? .semibold : .medium))
              .foregroundStyle(foreground)
            Text(song.artist).font(.system(size: 13)).foregroundStyle(dim)
          }.lineLimit(1)
          Spacer(minLength: 4)
                  if shared && !history, let video = song.video {
            if room.snapshot?.buffered?.contains(video.id) == true {
              Image(systemName: "bolt.circle.fill").foregroundStyle(.mint)
                .help("Buffered on server · cleared if skipped").accessibilityLabel("Buffered")
            } else if room.snapshot?.bufferIssues?[video.id] != nil {
              Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
                .accessibilityLabel("Audio unavailable offline")
            } else if room.snapshot?.preparing?.contains(video.id) == true || room.snapshot?.prefetching == video.id {
              ProgressView().controlSize(.small).help("Buffering on server")
            } else if room.snapshot?.saved?.contains(video.id) == true {
              Image(systemName: "checkmark.circle.fill").foregroundStyle(dim)
                .help("Saved on server").accessibilityLabel("Saved on server")
            }
          }
                  Text(duration(song.seconds)).monospacedDigit().font(.caption).foregroundStyle(dim)
        }.contentShape(.rect)
      }.buttonStyle(TouchFeedback(scale: 0.985))
      Menu {
        actions(index, song)
      } label: {
        Image(systemName: "ellipsis").font(.body.bold()).foregroundStyle(foreground)
          .frame(width: 38, height: 44).contentShape(.rect)
      }.buttonStyle(.plain).accessibilityLabel("Options for " + song.title)
    }
    .padding(.leading, first ? 11 : 1).padding(.trailing, first ? 1 : 0)
    .frame(height: first ? 74 : 62)
    .songDrag(song)
    .background {
      if first {
        let capsule = RoundedRectangle(cornerRadius: 21, style: .continuous)
        capsule.fill(
          LinearGradient(
            colors: [foreground.opacity(0.17), foreground.opacity(0.065)], startPoint: .topLeading,
            endPoint: .bottomTrailing)
        )
        .overlay {
          capsule.strokeBorder(
            LinearGradient(
              colors: [foreground.opacity(0.26), foreground.opacity(0.045)],
              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
        }
      }
    }.contextMenu { actions(index, song) }
  }
  private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: name).font(.system(size: 16, weight: .semibold)).foregroundStyle(foreground)
        .frame(width: 36, height: 36).glassEffect(.regular.interactive(), in: .circle)
    }.buttonStyle(TouchFeedback()).accessibilityLabel(label)
  }
  var body: some View {
    let list = items
    let upcoming = Array(list.indices.filter { $0 > current })
    let preceding = Array(list.indices.filter { $0 < current }.reversed())
    let visible = history ? preceding : upcoming
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          Text(history ? "History" : "Up Next").font(
            .system(size: 24, weight: .bold, design: .rounded)
          ).foregroundStyle(foreground)
          HStack(spacing: 5) {
            Image(systemName: shared ? "hifispeaker.2.fill" : player.television != nil ? "tv" : Output.deviceIcon)
            Text(total(list, visible)).monospacedDigit()
          }.lineLimit(1).font(.caption.weight(.medium)).foregroundStyle(dim)
        }
        Spacer(minLength: 2)
        if history {
          icon("chevron.backward", "Up Next") { history = false }
        } else {
          icon("plus", "Add songs") { adding = true }
          Menu {
            Button("History", systemImage: "clock") { history = true }.disabled(preceding.isEmpty)
            Button("Shuffle Upcoming", systemImage: "shuffle") {
              if shared { send("shuffle") } else { player.shuffleUpcoming() }
            }.disabled(upcoming.count < 2)
            Button("Clear Upcoming", systemImage: "text.badge.minus", role: .destructive) {
              confirming = true
            }.disabled(upcoming.isEmpty)
          } label: {
            Image(systemName: "ellipsis").font(.body.bold()).foregroundStyle(foreground)
              .frame(width: 36, height: 36).glassEffect(.regular.interactive(), in: .circle)
          }.buttonStyle(.plain).accessibilityLabel("Queue options")
        }
      }.padding(.bottom, 14)
          if shared && !history && !upcoming.isEmpty {
        readiness(list, upcoming).padding(.bottom, 12)
      }
          if let i = visible.first {
        row(list[i], index: i, first: true).padding(.bottom, 6)
        LazyVStack(spacing: 0) {
          ForEach(visible.dropFirst(), id: \.self) { i in
            row(list[i], index: i, first: false)
            if i != visible.last {
              Rectangle().fill(foreground.opacity(0.09)).frame(height: 0.5).padding(.leading, 57)
            }
          }
        }
      } else {
        VStack(spacing: 12) {
          Image(systemName: "music.note.list").font(.system(size: 32)).foregroundStyle(dim)
          Text(history ? "No earlier songs" : "You’re all caught up").font(.headline)
            .foregroundStyle(foreground)
          if !history { Button("Add songs") { adding = true }.buttonStyle(.bordered) }
        }.frame(maxWidth: .infinity).padding(.vertical, 32)
      }
    }.animation(reduced ? nil : .smooth(duration: 0.24), value: history)
      .animation(reduced ? nil : .smooth(duration: 0.24), value: list.map(\.id))
      .sheet(isPresented: $adding) {
        NavigationStack {
          RoomSearch(local: !shared, library: library, room: room).toolbar { Button("Done") { adding = false } }
        }
      }
      .confirmationDialog(
        "Clear upcoming songs? The current song will keep playing.", isPresented: $confirming,
        titleVisibility: .visible
      ) {
        Button("Clear Upcoming", role: .destructive) {
          if shared { send("trim") } else { player.clearUpcoming() }
        }
      }
  }
}
