import SwiftUI

struct DiscoverPage: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @ObservedObject var store: PlaylistStore
  @ObservedObject var favourites: Favourites
  @Binding var expanded: Bool
  @Binding var tab: Int
  @ObservedObject var feed: DiscoveryFeed
  @AppStorage("continuousDiscovery") private var continuous = true
  @State private var nearEnd = false
  @AppStorage("hiddenDiscoveries") private var exclusions = ""
  private var hidden: Set<String> { Set(exclusions.split(separator: ",").map(String.init)) }
  private func loadMore(manual: Bool = false) {
    guard (manual || (continuous && nearEnd && feed.problem == nil)), !expanded, tab == 3 else { return }
    feed.more()
  }

  private func play(_ first: Track, _ items: [Track]) {
    Task {
      await library.playFavourite(first, queue: items)
      guard library.current?.id == first.id else { return }
      feed.followed(items)
      expanded = true
      let start = library.elapsed
      try? await Task.sleep(for:.seconds(35))
      if !Task.isCancelled, library.current?.id == first.id, library.playing,
         !library.buffering, (25...45).contains(library.elapsed-start) {
        DiscoveryTaste.learn(first,.finish)
      }
    }
  }
  private func row(_ pick: Suggestion, _ items: [Track]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      MusicRow(
        song: pick.track, current: library.current?.id == pick.id, playing: library.playing,
        action: {
          guard let offset=items.firstIndex(where: { $0.id == pick.id }) else {return}
          play(pick.track, Array(items.dropFirst(offset)))
        }
      ) {
        FavouriteButton(pick.track, library: library)
        Menu {
          QueueActions(track: pick.track, library: library)
          Button("More like this", systemImage: "waveform") {
            DiscoveryTaste.learn(pick.track,.more)
            feed.focus = pick.track.video
            feed.refresh()
          }
          Button("Not for me", systemImage: "hand.thumbsdown") {
            DiscoveryTaste.learn(pick.track,.hide)
            exclusions = hidden.union([pick.id]).joined(separator: ",")
          }
        } label: {
          Image(systemName: "ellipsis").frame(width: 36, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Song options")
      }
      Label(pick.why, systemImage: "sparkles")
        .font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 68).padding(
          .bottom, 10)
      Divider().padding(.leading, 68)
    }
  }
  private var filters: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(feed.options, id: \.0) { item in
          Button {
            feed.focus = nil
            feed.choice = item.0
            feed.refresh()
          } label: {
            Text(item.1).font(.subheadline.weight(.semibold))
              .padding(.horizontal, 16).frame(height: 38)
              .foregroundStyle(feed.active == item.0 ? Color.white : Color.primary)
              .background(feed.active == item.0 ? Color.pink : Color.primary.opacity(0.08), in: .capsule)
          }.buttonStyle(TouchFeedback()).accessibilityAddTraits(feed.active == item.0 ? .isSelected : [])
        }
      }
    }.scrollIndicators(.hidden).contentMargins(.horizontal, 20, for: .scrollContent).padding(
      .horizontal, -20)
  }
  var body: some View {
    let mix = feed.displayed
    let items = mix.map(\.track)
    let startingMix = Array(items.prefix(15))
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        TitleRow(title: "Discover") {
          if feed.options.count > 1 {
            Button {
              feed.refresh()
            } label: {
              GlassIcon(icon: "arrow.clockwise")
            }.accessibilityLabel("Refresh mix").disabled(feed.loading)
            Menu {
              Toggle("Continuous feed", isOn: $continuous)
              Toggle("New artists only", isOn: $feed.wider)
              Button("Reset discovery learning",systemImage:"arrow.counterclockwise") {
                DiscoveryTaste.reset()
                feed.focus = nil
                feed.refresh()
              }
              if !hidden.isEmpty {
                Button("Restore hidden songs") {
                  exclusions = ""
                  feed.refresh()
                }
              }
            } label: {
              GlassIcon(icon: "slider.horizontal.3", selected: feed.wider)
            }.accessibilityLabel("Tune mix")
          }
        }
        if feed.options.count == 1 {
          ContentUnavailableView {
            Label("What do you love?", systemImage: "heart.circle")
          } description: {
            Text(
              "Heart a song in Search or add it to a playlist. Discover uses those songs to find music for you."
            )
          } actions: {
            Button("Find music") { tab = 1 }.buttonStyle(.borderedProminent)
          }.frame(maxWidth: .infinity)
          .padding(.top, 65)
        } else {
          filters.padding(.vertical, 14)
          if let focus = feed.focus {
            Button {
              feed.focus = nil
              feed.refresh()
            } label: {
              Label("More like " + focus.title, systemImage:"xmark.circle.fill")
                .lineLimit(1).font(.subheadline.weight(.semibold))
            }.padding(.bottom,10)
          }
          HStack {
            Text(feed.wider ? "New artists" : "Your discovery mix").font(.title2.bold())
            Spacer()
            if !items.isEmpty && !feed.loading {
              Button {
                store.sheet = .new(startingMix)
              } label: {
                Label("Save mix", systemImage: "plus.circle.fill").font(
                  .subheadline.weight(.semibold)
                ).frame(minHeight: 44)
              }
            }
          }
          if feed.loaded != feed.request || (feed.loading && feed.picks.isEmpty) {
            ProgressView("Finding songs…").frame(maxWidth: .infinity).padding(.top, 55)
          } else if items.isEmpty {
            ContentUnavailableView {
              Label("Try another mix", systemImage: "music.note")
            } description: {
              Text(feed.problem ?? "Try another playlist or heart more songs to widen your mix.")
            } actions: {
              Button("Refresh") { feed.refresh() }
            }.frame(maxWidth: .infinity)
          } else {
            Text(continuous ? "Keep scrolling, or just keep listening. Saving keeps the first 15." : "Choose More like this in ••• to tune your next picks.").font(.subheadline)
              .foregroundStyle(.secondary).padding(.bottom, 16)
            PlayActions(songs: items, start: play).padding(.bottom, 10)
            ForEach(mix) { pick in row(pick, items) }
            VStack(spacing: 10) {
              if let problem = feed.problem {
                Text(problem).foregroundStyle(.secondary).font(.subheadline)
              }
              if feed.loading {
                ProgressView("Finding more matches…")
              } else if !continuous || feed.problem != nil || nearEnd {
                Button { loadMore(manual:true) } label: {
                  Label(feed.problem == nil ? "Load more" : "Try again",systemImage:"arrow.clockwise")
                    .font(.headline).frame(maxWidth:.infinity,minHeight:48)
                    .glassEffect(.regular.interactive(),in:.capsule)
                }.buttonStyle(TouchFeedback())
              }
            }.frame(maxWidth:.infinity).padding(.top,16)
          }
        }
      }.padding(.horizontal, 20).padding(.bottom, 32)
    }.responsiveScroll().pageWash(items.first)
      .onScrollGeometryChange(for: Bool.self) { g in
        g.contentSize.height > 0 && g.contentSize.height - g.visibleRect.maxY < 550
      } action: { _, close in
        nearEnd = close
        if close { loadMore() }
      }
      .onChange(of: continuous) { _, enabled in
        if enabled {
          loadMore()
          feed.top()
        }
      }
      .onChange(of: expanded) { _, open in if !open { loadMore() } }
      .onChange(of: tab) { _, value in if value == 3 { loadMore() } }
      .id(feed.request)
      .task(id: feed.request) { feed.start() }
  }
}
