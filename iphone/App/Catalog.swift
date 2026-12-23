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
