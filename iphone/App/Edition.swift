import Foundation

enum Edition {
  static let name = "Musyca"
  static let home = "Home server"
  static let homeSpeakers = "Play on a speaker"
  static let knowsHome = false
  static let about = [
    "Free software under the GNU General Public License, version 3. Playback is built on [YMusic V4](https://github.com/ymusic-io/YMusicV4) by the YMusic authors.",
    "Musyca is not made or approved by YouTube or Google. Songs from Search are streamed from YouTube as a guest, never saved, and [YouTube’s terms](https://www.youtube.com/terms) apply to you when you use it.",
  ]
  static let links: [(name: String, address: String)] = [
    ("Source code", "https://github.com/lucaperullo/musyca"), ("YMusic V4", "https://github.com/ymusic-io/YMusicV4"), ("LRCLIB", "https://lrclib.net"),
  ]
  static let lyrics = "Sends the song’s title and artist to LRCLIB, and nothing else"
}
