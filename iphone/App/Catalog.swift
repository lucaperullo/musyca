import Foundation

// Nothing of the interface here: the TV and podcast checks compile these on their own.
struct Video: Codable, Identifiable, Hashable {
  let id: String
  let title: String
  let artist: String
  let art: URL?
  let length: String
  /// A podcast episode
  var podcast: Bool? = nil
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

  /// The person's own language. The app itself speaks only English, and that is what its locale says.
  static var ownLanguage: String {
    Locale(identifier: Locale.preferredLanguages.first ?? "en").language.languageCode?.identifier ?? "en"
  }

  /// `query`: the path already carries one. `language`: what titles come in when they have translations.
  static func catalog(_ path: String, fields: Object, language: String = "en", query: Bool = false) async throws -> Any {
    // It refuses the whole question when it doesn't know the country, as with China.
    let country = Locale.current.region?.identifier ?? "IT"
    if let answer = try await catalog(path, fields: fields, language: language, country: country, query: query) { return answer }
    guard country != "US" || language != "en",
      let answer = try await catalog(path, fields: fields, language: "en", country: "US", query: query)
    else { throw HomeError("Music catalogue unavailable.") }
    return answer
  }

  /// Nothing when the question itself was refused.
  private static func catalog(_ path: String, fields: Object, language: String, country: String, query: Bool) async throws -> Any? {
    let version = "1.20260707.12.00"
    let origin = "https://music.youtube.com"
    var req = URLRequest(
      url: URL(string: origin + "/youtubei/v1/" + path + (query ? "&" : "?") + "prettyPrint=false")!, timeoutInterval: 15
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
      "hl": language,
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
}

extension Catalog {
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
}
