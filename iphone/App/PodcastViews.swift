import SwiftUI

/// Songs and podcasts in Search: a show's picture is drawn like a song's.
extension PodcastShow {
  var sleeve: Track { .online(Video(id: id, title: name, artist: by, art: art, length: "")) }
}

/// An episode in a list. Playing one queues it and the ones after it.
struct EpisodeRow: View {
  @ObservedObject var library: Library
  let video: Video
  let list: [Video]
  var date: String? = nil
  @Binding var expanded: Bool

  var body: some View {
    let song = Track.online(video)
    MusicRow(
      song: song, current: library.current?.id == song.id, playing: library.playing,
      subtitle: date.map { $0.isEmpty ? video.artist : $0 },
      action: {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if library.current?.id == song.id {
          expanded = true
          return
        }
        let start = list.firstIndex { $0.id == video.id } ?? 0
        Task {
          await library.playFavourite(song, queue: list.dropFirst(start).map(Track.online))
          expanded = library.current?.id == song.id
        }
      }
    ) {
      #if !targetEnvironment(macCatalyst)  // On a Mac the row itself shows it.
      Text(video.length).monospacedDigit().font(.caption).foregroundStyle(.secondary)
      #endif
      FavouriteButton(song, library: library)
    }.contextMenu {
      QueueActions(track: song, library: library)
      ShareLink(item: video.musicURL) { Label("Share Episode", systemImage: "square.and.arrow.up") }
    }
  }
}

/// What the last podcast search found, kept while a show is open.
struct PodcastFound {
  var term = ""
  var shows: [PodcastShow] = []
  var episodes: [Video] = []
}

/// Search's Podcasts chip: shows, then single episodes.
struct PodcastResults: View {
  @ObservedObject var library: Library
  let term: String
  /// Return was pressed: no need to wait
  let submission: Int
  @Binding var expanded: Bool
  let open: (PodcastShow) -> Void
  @Binding var found: PodcastFound
  @State private var error: String?
  @State private var retry = 0

  private func lookup() async {
    error = nil
    guard !term.isEmpty, term != found.term else { return }
    do {
      try await Task.sleep(for: .milliseconds(360))
      let answer = try await Catalog.podcasts(term)
      try Task.checkCancellation()
      found = PodcastFound(term: term, shows: answer.shows, episodes: answer.episodes)
    } catch {
      guard !Task.isCancelled else { return }
      self.error = error.localizedDescription
    }
  }

  private func heading(_ text: String) -> some View {
    Text(text).font(.title2.bold()).padding(.top, 26).padding(.bottom, 9)
  }

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      if term.isEmpty {
        let heard = library.recent.filter(\.episode).compactMap(\.video)
        if heard.isEmpty {
          ContentUnavailableView {
            Label("Podcasts", systemImage: "mic.fill").foregroundStyle(.pink)
          } description: {
            Text("Find a show or an episode to start listening.")
          }.frame(maxWidth: .infinity).padding(.top, 70)
        } else {
          heading("Recently Played")
          ForEach(heard) { EpisodeRow(library: library, video: $0, list: heard, expanded: $expanded) }
        }
      } else if term != found.term {
        if let error {
          ContentUnavailableView {
            Label("Search unavailable", systemImage: "wifi.exclamationmark")
          } description: {
            Text(error)
          } actions: {
            Button("Try Again") { retry += 1 }.buttonStyle(.bordered)
          }.frame(maxWidth: .infinity)
        } else {
          ProgressView().frame(maxWidth: .infinity).padding(.top, 55)
        }
      } else if found.shows.isEmpty && found.episodes.isEmpty {
        ContentUnavailableView.search(text: term)
      } else {
        if !found.shows.isEmpty {
          heading("Shows")
          ForEach(found.shows.prefix(6)) { show in
            Button {
              UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
              open(show)
            } label: {
              HStack(spacing: 13) {
                Cover(track: show.sleeve, radius: 10).frame(width: 55, height: 55)
                VStack(alignment: .leading, spacing: 4) {
                  Text(show.name).font(.body.weight(.medium))
                  Text(show.by).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
              }.padding(.vertical, 8).contentShape(.rect)
            }.buttonStyle(TouchFeedback(scale: 0.985))
          }
        }
        if !found.episodes.isEmpty {
          heading("Episodes")
          ForEach(found.episodes) { EpisodeRow(library: library, video: $0, list: found.episodes, expanded: $expanded) }
        }
      }
    }.task(id: term + "#\(submission).\(retry)") { await lookup() }
  }
}

/// One show: its picture and its episodes, newest first.
struct ShowView: View {
  @ObservedObject var library: Library
  let show: PodcastShow
  @Binding var expanded: Bool
  let back: () -> Void
  @State private var page: ShowPage?
  @State private var busy = false
  @State private var error: String?

  private func load() async {
    guard !busy else { return }
    busy = true
    error = nil
    defer { busy = false }
    do {
      var next = try await Catalog.show(show.id, named: page?.name ?? show.name, more: page?.more)
      if let old = page {
        let known = Set(old.episodes.map(\.id))
        next.episodes = old.episodes + next.episodes.filter { !known.contains($0.id) }
        next.name = old.name
        next.by = old.by
        next.art = old.art
      }
      page = next
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }

  var body: some View {
    let videos = page?.episodes.map(\.video) ?? []
    let face = PodcastShow(id: show.id, name: show.name, by: show.by, art: page?.art ?? show.art).sleeve
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        Button(action: back) { GlassIcon(icon: "chevron.left") }
          .buttonStyle(TouchFeedback()).accessibilityLabel("Back").padding(.top, 8)
        VStack(spacing: 8) {
          Cover(track: face, radius: 18, large: true).frame(width: 160, height: 160)
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6).padding(.bottom, 10)
          Text(show.name).font(.system(.title, design: .rounded, weight: .bold)).multilineTextAlignment(.center)
          Text(page.map { $0.by.isEmpty ? show.by : $0.by } ?? show.by).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.bottom, 18)
        if let first = videos.first {
          Button {
            Task {
              await library.playFavourite(.online(first), queue: videos.map(Track.online))
              expanded = library.current?.id == Track.online(first).id
            }
          } label: {
            Label("Play", systemImage: "play.fill").font(.body.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 47).foregroundStyle(.white)
              .background(Color(red: 0.94, green: 0.14, blue: 0.31).gradient, in: .capsule)
          }.buttonStyle(TouchFeedback()).padding(.bottom, 12)
        }
        ForEach(page?.episodes ?? []) {
          EpisodeRow(library: library, video: $0.video, list: videos, date: $0.date, expanded: $expanded)
        }
        VStack(spacing: 10) {
          if let error { Text(error).font(.subheadline).foregroundStyle(.secondary) }
          if busy {
            ProgressView("Loading…")
          } else if page?.more != nil || error != nil {
            Button { Task { await load() } } label: {
              Label(error == nil ? "Load more" : "Try again", systemImage: "arrow.clockwise")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                .glassEffect(.regular.interactive(), in: .capsule)
            }.buttonStyle(TouchFeedback())
          }
        }.frame(maxWidth: .infinity).padding(.top, 16)
      }.padding(.horizontal, 20).padding(.bottom, 32)
    }.responsiveScroll().pageWash(face)
      .task { if page == nil { await load() } }
  }
}
