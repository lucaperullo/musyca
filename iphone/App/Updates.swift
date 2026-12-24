import SwiftUI

/// A newer version of this app, looked for once a day where `Edition.updates` says. An iPhone app can't replace
/// itself: AltStore or SideStore install the new file with one tap, and without them its page opens.
@MainActor
final class Updates: ObservableObject {
  struct Found: Codable, Equatable {
    let version: String
    let file: URL
    let page: URL
    let size: Int
    var weight: String { "\(max(1, Int((Double(size) / 1e6).rounded()))) MB" }
  }
  struct Release: Decodable {
    struct File: Decodable {
      let name: String
      let size: Int
      let browser_download_url: URL
    }
    let tag_name: String
    let html_url: URL
    var draft: Bool?
    var prerelease: Bool?
    let assets: [File]
  }
  static let shared = Updates()
  @Published private(set) var found: Found? = {
    // Found before the app was closed, unless it has been installed since
    let kept = UserDefaults.standard.data(forKey: "updateFound").flatMap { try? JSONDecoder().decode(Found.self, from: $0) }
    return kept.flatMap { after($0.version, own) ? $0 : nil }
  }()
  @Published private(set) var looking = false
  @Published private(set) var unreachable = false
  @Published private(set) var looked = UserDefaults.standard.double(forKey: "updatesLooked")

  static var own: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

  /// Whether version `a` comes after `b`: 1.10.0 after 1.9.3
  nonisolated static func after(_ a: String, _ b: String) -> Bool {
    func parts(_ v: String) -> [Int] {
      v.drop { $0 == "v" || $0 == "V" }.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }.split(separator: ".").map { Int($0) ?? 0 }
    }
    let x = parts(a), y = parts(b)
    for i in 0..<max(x.count, y.count) {
      let m = i < x.count ? x[i] : 0, n = i < y.count ? y[i] : 0
      if m != n { return m > n }
    }
    return false
  }
  /// What the release says, nil if it isn't newer or has no file for this app
  nonisolated static func read(_ release: Release, file: String, own: String) -> Found? {
    guard release.draft != true, release.prerelease != true, after(release.tag_name, own),
      let it = release.assets.first(where: { $0.name == file })
    else { return nil }
    return Found(
      version: String(release.tag_name.drop { $0 == "v" || $0 == "V" }), file: it.browser_download_url,
      page: release.html_url, size: it.size)
  }

  /// Once a day by itself, or at once when asked
  func look(asked: Bool = false, tell: ((Found) -> Void)? = nil) async {
    guard let place = Edition.updates, !looking else { return }
    let now = Date().timeIntervalSince1970, defaults = UserDefaults.standard
    guard asked || ((defaults.object(forKey: "updates") as? Bool ?? true) && !(0..<86400).contains(now - looked)) else { return }
    looking = true
    unreachable = false
    defer { looking = false }
    var request = URLRequest(url: place.address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    request.setValue(Edition.name, forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    guard let (data, answer) = try? await URLSession.shared.data(for: request),
      (answer as? HTTPURLResponse)?.statusCode == 200, let release = try? JSONDecoder().decode(Release.self, from: data)
    else { return unreachable = true }
    looked = now
    defaults.set(now, forKey: "updatesLooked")
    found = Self.read(release, file: place.file, own: Self.own)
    defaults.set(try? JSONEncoder().encode(found), forKey: "updateFound")
    // Said once for each version. It stays in Settings, About.
    if let found, !asked, defaults.string(forKey: "updateTold") != found.version {
      defaults.set(found.version, forKey: "updateTold")
      tell?(found)
    }
  }

  /// The app that can install files on this iPhone, if there is one: its address and its name
  static var helper: (scheme: String, name: String)? {
    #if targetEnvironment(macCatalyst)
    nil
    #else
    [("altstore", "AltStore"), ("sidestore", "SideStore")].first { UIApplication.shared.canOpenURL(URL(string: $0.0 + "://")!) }
    #endif
  }
  static func link(_ scheme: String, _ what: String, _ target: URL) -> URL? {
    var link = URLComponents()
    link.scheme = scheme
    link.host = what
    link.queryItems = [URLQueryItem(name: "url", value: target.absoluteString)]
    return link.url
  }
  func get(_ found: Found) {
    if let helper = Self.helper, let link = Self.link(helper.scheme, "install", found.file) { return UIApplication.shared.open(link) }
    #if targetEnvironment(macCatalyst)
    UIApplication.shared.open(found.file)
    #else
    UIApplication.shared.open(found.page)
    #endif
  }
}

/// In Settings, About: what is new, and whether the app looks for it by itself
struct UpdateSettings: View {
  @ObservedObject var updates = Updates.shared
  @AppStorage("updates") private var itself = true
  private func how(_ found: Updates.Found) -> String {
    #if targetEnvironment(macCatalyst)
    return found.weight + ". Your browser fetches it."
    #else
    if let helper = Updates.helper { return found.weight + ". \(helper.name) installs it." }
    return found.weight + ". Put it on your iPhone the way you did the first time."
    #endif
  }
  var body: some View {
    if let place = Edition.updates {
      VStack(spacing: 0) {
        if let found = updates.found {
          SettingsLine(label: "\(Edition.name) \(found.version) is here", detail: how(found)) {
            SettingsPill(Updates.helper == nil ? "Get it" : "Update", icon: "arrow.down") { updates.get(found) }
          }
          SettingsRule()
          SettingsLine(label: "What’s new", detail: "On the page of this version") {
            SettingsPill("Read") { UIApplication.shared.open(found.page) }
          }
        } else {
          SettingsLine(
            label: updates.looking
              ? "Looking for a new version…"
              : updates.unreachable ? "Couldn’t look for a new version" : updates.looked > 0 ? "This is the newest version" : "New versions",
            detail: updates.unreachable ? "Check your connection and try again." : ""
          ) {
            if !updates.looking { SettingsPill("Look now", icon: "arrow.clockwise") { Task { await updates.look(asked: true) } } }
          }
        }
        if let helper = Updates.helper, let link = Updates.link(helper.scheme, "source", place.source) {
          SettingsRule()
          SettingsLine(label: "Updates through \(helper.name)", detail: "It tells you about every new version and installs it") {
            SettingsPill("Add") { UIApplication.shared.open(link) }
          }
        }
        SettingsRule()
        SettingsChoice(label: "Look by itself", detail: "Asks GitHub once a day", on: $itself)
      }.panel().padding(.top, 20)
    }
  }
}

extension Library {
  func lookForUpdate() async {
    await Updates.shared.look { [weak self] found in
      self?.player.show(
        MusicNotice(
          title: "\(Edition.name) \(found.version) is here", detail: "A new version, " + found.weight, icon: "arrow.down.circle.fill",
          action: Updates.helper == nil ? "Get it" : "Update", run: { Updates.shared.get(found) }))
    }
  }
}
