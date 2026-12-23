import Foundation

/// What to say when the engine can't play a song, and whether the music may go on with the next one.
struct PlayTrouble: Equatable {
  let title: String
  let detail: String
  let goesOn: Bool
  /// A lost connection, say: worth a second try before anyone hears of it
  var hiccup = false

  init(song: String, code: String?, message: String?) {
    let said = (message ?? "").split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    let cannot = "Can’t play “\(song)”"
    func has(_ pattern: String) -> Bool { (message ?? "").range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    if has("confirm your age") {
      (title, detail, goesOn) = (cannot, "YouTube only plays it after signing in.", true)
    } else if has(#"\bbot\b"#) {
      (title, detail, goesOn) = ("YouTube wants a sign-in", "It doesn’t trust this connection right now. Try again later.", false)
    } else if ["LOGIN_REQUIRED", "UNPLAYABLE", "ERROR"].contains(code ?? "") {
      (title, detail, goesOn) = (cannot, said.isEmpty ? "YouTube doesn’t offer it here." : said, true)
    } else {
      (title, detail, goesOn) = (cannot, said.isEmpty ? "Check your connection, then tap play." : (message ?? said), false)
      hiccup = true
    }
  }
}
