import AVKit
import SwiftUI

struct Video: Codable, Identifiable, Hashable {
  let id: String
  let title: String
  let artist: String
  let art: URL?
  let length: String
  var seconds: Double {
    length.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
  }
  var musicURL: URL { URL(string: "https://music.youtube.com/watch?v=" + id)! }
}

// Adapted from YMusicV4 engine-js/src/logic/yt/{ytmusic,musicCommands,musicParse}.ts.
enum Catalog {
  typealias Object = [String: Any]
  private static let guest: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    return URLSession(configuration: config)
  }()

  private static func catalog(_ path: String, fields: Object) async throws -> Any {
    // It refuses the whole question when it doesn't know the country, as with China.
    let country = Locale.current.region?.identifier ?? "IT"
    if let answer = try await catalog(path, fields: fields, country: country) { return answer }
    guard country != "US", let answer = try await catalog(path, fields: fields, country: "US")
    else { throw HomeError("Music catalogue unavailable.") }
    return answer
  }

  /// Nothing when the question itself was refused.
  private static func catalog(_ path: String, fields: Object, country: String) async throws -> Any? {
    let version = "1.20260707.12.00"
    let origin = "https://music.youtube.com"
    var req = URLRequest(
      url: URL(string: origin + "/youtubei/v1/" + path + "?prettyPrint=false")!, timeoutInterval: 15
    )
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(origin, forHTTPHeaderField: "Origin")
    req.setValue("67", forHTTPHeaderField: "X-Youtube-Client-Name")
    req.setValue(version, forHTTPHeaderField: "X-Youtube-Client-Version")
    req.setValue(
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
      forHTTPHeaderField: "User-Agent")
    let client = [
      "clientName": "WEB_REMIX", "clientVersion": version, "platform": "DESKTOP",
      "hl": Locale.current.language.languageCode?.identifier ?? "en",
      "gl": country,
    ]
    var data = fields
    data["context"] = ["client": client]
    req.httpBody = try JSONSerialization.data(withJSONObject: data)
    let (body, response) = try await guest.data(for: req)
    let status = (response as? HTTPURLResponse)?.statusCode
    if status == 400 { return nil }
    guard status == 200 else { throw HomeError("Music catalogue unavailable.") }
    return try JSONSerialization.jsonObject(with: body)
  }

  static func neighbours(of video: Video) async throws -> [Video] {
    let root = try await catalog(
      "next", fields: ["videoId": video.id, "playlistId": "RDAMVM" + video.id, "isAudioOnly": true])
    var tracks: [Video] = []
    var seen: Set<String> = [video.id]
    func visit(_ node: Any) {
      if let array = node as? [Any] {
        array.forEach(visit)
        return
      }
      guard let object = node as? Object else { return }
      guard let row = object["playlistPanelVideoRenderer"] as? Object else {
        object.values.forEach(visit)
        return
      }
      func value(_ field: String) -> String? {
        let item = row[field] as? Object
        return (item?["runs"] as? [Object])?.first?["text"] as? String ?? item?["simpleText"]
          as? String
      }
      guard let id = row["videoId"] as? String,
        id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
        let title = value("title"), let artist = value("shortBylineText"),
        let length = value("lengthText"),
        seen.insert(id).inserted
      else { return }
      let images = (row["thumbnail"] as? Object)?["thumbnails"] as? [Object]
      let art = (images?.last?["url"] as? String).flatMap(URL.init(string:))
      tracks.append(Video(id: id, title: title, artist: artist, art: art, length: length))
    }
    visit(root)
    return tracks
  }

  static func find(_ text: String) async throws -> [Video] {
    let root = try await catalog(
      "search", fields: ["query": text, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"])
    var videos: [Video] = []
    func visit(_ node: Any) {
      if let array = node as? [Any] {
        array.forEach(visit)
        return
      }
      guard let obj = node as? Object else { return }
      guard let row = obj["musicResponsiveListItemRenderer"] as? Object else {
        obj.values.forEach(visit)
        return
      }
      guard let id = (row["playlistItemData"] as? Object)?["videoId"] as? String,
        id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
        !videos.contains(where: { $0.id == id }),
        let columns = row["flexColumns"] as? [Object], columns.count >= 2
      else { return }
      func runs(_ idx: Int) -> [String] {
        let col = columns[idx]["musicResponsiveListItemFlexColumnRenderer"] as? Object
        let runs = (col?["text"] as? Object)?["runs"] as? [Object]
        return runs?.compactMap { $0["text"] as? String } ?? []
      }
      let thumb = (row["thumbnail"] as? Object)?["musicThumbnailRenderer"] as? Object
      let images = (thumb?["thumbnail"] as? Object)?["thumbnails"] as? [Object]
      let art = (images?.last?["url"] as? String).flatMap(URL.init(string:))
      let meta = runs(1)
      guard let title = runs(0).first else { return }
      videos.append(
        Video(
          id: id, title: title, artist: meta.first ?? "YouTube Music", art: art,
          length: meta.last?.contains(":") == true ? meta.last! : ""))
    }
    visit(root)
    return videos
  }

  struct Match: Decodable {
    let id: Int
    let syncedLyrics: String?
    let duration: Double?
    let trackName: String?
  }

  static func lyrics(_ video: Video) async throws -> [Word] {
    func search(_ params: [URLQueryItem]) async throws -> [Match] {
      var url = URLComponents(string: "https://lrclib.net/api/search")!
      url.queryItems = params
      var req = URLRequest(url: url.url!, timeoutInterval: 8)
      req.setValue("Musyca/1.0", forHTTPHeaderField: "User-Agent")
      let (data, response) = try await URLSession.shared.data(for: req)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw URLError(.badServerResponse)
      }
      return try JSONDecoder().decode([Match].self, from: data).filter {
        !($0.syncedLyrics ?? "").isEmpty
      }
    }
    let duration = video.seconds
    var candidates = try await search([
      .init(name: "track_name", value: video.title),
      .init(name: "artist_name", value: video.artist),
    ])
    let baseName =
      video.title.components(separatedBy: CharacterSet(charactersIn: "([")).first?
      .trimmingCharacters(in: .whitespaces) ?? video.title
    if candidates.isEmpty {
      try Task.checkCancellation()
      candidates = try await search([.init(name: "q", value: baseName + " " + video.artist)]).filter
      {
        $0.trackName?.localizedCaseInsensitiveContains(baseName) == true
      }
    }
    func distance(_ match: Match) -> Double {
      guard duration > 0, let actual = match.duration else { return 0 }
      return abs(actual - duration)
    }
    guard let match = candidates.min(by: { distance($0) < distance($1) }),
      distance(match) < max(12, duration * 0.05)
    else { return [] }
    return Timing.parse(match.syncedLyrics ?? "", duration: match.duration ?? duration)
  }
}

struct AirPlay: UIViewRepresentable {
  func makeUIView(context: Context) -> AVRoutePickerView {
    let picker = AVRoutePickerView()
    picker.tintColor = .label
    picker.activeTintColor = .systemPink
    return picker
  }
  func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct MusicSearch: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @Binding var expanded: Bool
  @State private var query = ""
  @State private var found: [Video] = []
  @State private var busy = false
  @State private var error: String?
  @State private var submission = 0
  @State private var immediate = false
  private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func lookup() async {
    let title = term
    let now = immediate
    immediate = false
    error = nil
    if title.isEmpty {
      busy = false
      found = []
      return
    }
    busy = true
    do {
      if !now { try await Task.sleep(for: .milliseconds(360)) }
      let items = try await Catalog.find(title)
      try Task.checkCancellation()
      found = items
      busy = false
    } catch {
      guard !Task.isCancelled else { return }
      busy = false
      found = []
      self.error = error.localizedDescription
    }
  }

  private func result(_ item: Video, results: [Video]) -> some View {
    let song = Track.online(item)
    return MusicRow(
      song: song, current: library.current?.id == song.id, playing: library.playing,
      action: {
        UIApplication.shared.sendAction(
          #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if library.current?.id == song.id {
          expanded = true
          return
        }
        Task {
          await library.playOnline(item, results: results)
          expanded = library.current?.id == song.id
        }
      }
    ) {
      if library.online {
        Button("Add to home queue", systemImage: "plus.circle") { library.addToRoom([song]) }
          .labelStyle(.iconOnly).font(.title3).foregroundStyle(.pink).frame(width: 42, height: 44)
      } else {
        #if !targetEnvironment(macCatalyst)  // On a Mac the row itself shows it.
        Text(item.length).monospacedDigit().font(.caption).foregroundStyle(.secondary)
        #endif
      }
      FavouriteButton(song, library: library)
    }.contextMenu {
      QueueActions(track: song, library: library)
      ShareLink(item: item.musicURL) { Label("Share Song", systemImage: "square.and.arrow.up") }
    }
  }
  var body: some View {
    let results = term.isEmpty ? library.recent.compactMap(\.video) : found
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        TitleRow(title: "Search") {
          if busy { ProgressView().padding(.trailing, 8) }
        }
        SearchBox(query: $query, hint: "Songs or artists on YouTube Music") {
          immediate = true
          submission += 1
        }.padding(.top, 12)
        if !results.isEmpty {
          Text(term.isEmpty ? "Recently Played" : "YouTube Music")
            .font(.title2.bold()).padding(.top, 26).padding(.bottom, 9)
          ForEach(results) { video in result(video, results: results) }
        } else if busy {
          ForEach(0..<5, id: \.self) { _ in
            HStack(spacing: 14) {
              RoundedRectangle(cornerRadius: 10).frame(width: 55, height: 55)
              VStack(alignment: .leading, spacing: 8) {
                Capsule().frame(width: 150, height: 13)
                Capsule().frame(width: 90, height: 10)
              }
            }.foregroundStyle(.primary.opacity(0.08)).padding(.vertical, 8).accessibilityHidden(
              true)
          }.padding(.top, 12)
        } else if let error {
          ContentUnavailableView {
            Label("Search unavailable", systemImage: "wifi.exclamationmark")
          } description: {
            Text(error)
          } actions: {
            Button("Try Again") {
              immediate = true
              submission += 1
            }.buttonStyle(.bordered)
          }.frame(maxWidth: .infinity)
        } else if !term.isEmpty {
          ContentUnavailableView.search(text: term)
        } else {
          ContentUnavailableView {
            Label("YouTube Music", systemImage: "play.circle.fill").foregroundStyle(.pink)
          } description: {
            Text("Find a song or artist to start listening.")
          }.frame(maxWidth: .infinity)
          .padding(.top, 70)
        }
      }.padding(.horizontal, 20).padding(.bottom, 26)
    }.responsiveScroll().scrollDismissesKeyboard(.immediately)
      .pageWash(library.recent.first)
      .task(id: term + "#" + String(submission)) { await lookup() }
  }
}
