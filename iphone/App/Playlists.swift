import Foundation
import SwiftUI

struct PlaylistChanges: Encodable {
  /// What the others at home see of this device
  struct About: Encodable {
    let name: String
    let mixes: [Playlist]
  }
  let changes: [Playlist]
  let deleted: Set<UUID>
  /// None: the others don't see this device's playlists
  var about: About?
  /// The version of the others' playlists that is known here
  var house: String
}

/// Someone else at home, with their playlists and the mixes made for them.
struct Housemate: Codable, Equatable, Identifiable {
  let name: String
  let lists: [Playlist]
  let mixes: [Playlist]
  var id: String { name }
  var all: [Playlist] { lists + mixes }
}

struct House: Codable, Equatable {
  var version = ""
  /// Missing when nothing is new
  var members: [Housemate]?
}

/// What the home answers. An older one only knows the device's own playlists.
struct PlaylistAnswer: Decodable {
  let own: [Playlist]
  let house: House?
  private enum Key: CodingKey { case own, house }
  init(from decoder: Decoder) throws {
    if let known = try? decoder.container(keyedBy: Key.self) {
      own = try known.decode([Playlist].self, forKey: .own)
      house = try known.decode(House.self, forKey: .house)
    } else {
      own = try decoder.singleValueContainer().decode([Playlist].self)
      house = nil
    }
  }
}

enum PlaylistSheet: Identifiable {
  case new([Track])
  case choose(Track)
  case edit(UUID)
  case add(UUID)
  var id: String {
    switch self {
    case .new: return "new"
    case .choose(let song): return song.id
    case .edit(let id): return "edit" + id.uuidString
    case .add(let id): return "add" + id.uuidString
    }
  }
}

@MainActor
final class PlaylistStore: ObservableObject {
  @Published private var shelf = Shelf()
  @Published var sheet: PlaylistSheet?
  @Published var error: String?
  @Published private(set) var syncing = false
  @Published private(set) var lastIssue: String?
  /// The others at home, as they were last seen
  @Published private(set) var house = House()
  var members: [Housemate] { house.members ?? [] }
  /// The mixes of this device, for the others
  var mixes: () -> [Playlist] = { [] }
  private var file: URL
  private var houseFile: URL
  private var revision = 0
  private var available = true
  private var delayed: Task<Void, Never>?
  var lists: [Playlist] { shelf.lists }
  var pending: Bool { !shelf.dirty.isEmpty || !shelf.deleted.isEmpty }
  var state: String {
    if syncing { return "Syncing…" }
    if pending { return "Waiting to sync" }
    return lastIssue == nil ? "Home server" : "On this \(Output.phone.rawValue)"
  }

  init(directory: URL = Track.directory) {
    file = directory.appendingPathComponent("playlist-store.json")
    houseFile = directory.appendingPathComponent("household.json")
    if let data = try? Data(contentsOf: houseFile), let known = try? JSONDecoder().decode(House.self, from: data) { house = known }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: file.path) {
        shelf = try JSONDecoder().decode(Shelf.self, from: Data(contentsOf: file))
      } else {
        try write(shelf)
      }
    } catch {
      available = false
      self.error = error.localizedDescription
    }
  }

  static let sharesKey = "sharePlaylists"
  static var shares: Bool { UserDefaults.standard.object(forKey: sharesKey) as? Bool ?? true }

  func list(_ id: UUID) -> Playlist? { lists.first { $0.id == id } }
  func shared(_ id: UUID) -> (Playlist, by: String)? {
    for member in members { if let list = member.all.first(where: { $0.id == id }) { return (list, member.name) } }
    return nil
  }

  private func keep(_ found: House?) {
    // A home that is older knows no others; without news only the version comes.
    let next = found.map { $0.members == nil && $0.version == house.version ? house : $0 } ?? House()
    guard next != house else { return }
    house = next
    try? JSONEncoder().encode(next).write(to: houseFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  private func write(_ value: Shelf) throws {
    try JSONEncoder().encode(value).write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  @discardableResult
  private func commit(_ updated: Shelf) -> Bool {
    guard available else {
      error = "Your playlist file couldn’t be opened."
      return false
    }
    do { try write(updated) } catch {
      self.error = error.localizedDescription
      return false
    }
    revision += 1
    shelf = updated
    delayed?.cancel()
    delayed = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
      await self?.sync()
    }
    return true
  }

  @discardableResult
  func save(_ item: Playlist) -> Bool {
    var list = item
    list.name = list.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !list.name.isEmpty, list.name.count <= 80 else {
      error = "Use a name between 1 and 80 characters."
      return false
    }
    guard list.tracks.count <= 1000 else {
      error = "A playlist holds up to 1,000 songs."
      return false
    }
    var updated = shelf
    if let i = lists.firstIndex(where: { $0.id == list.id }) {
      updated.lists[i] = list
    } else {
      guard lists.count < 200 else {
        error = "Your server supports up to 200 playlists."
        return false
      }
      updated.lists.insert(list, at: 0)
    }
    updated.dirty.insert(list.id)
    updated.deleted.remove(list.id)
    return commit(updated)
  }

  /// Before a home is joined that wasn't paired: it has to get every playlist, not replace them.
  func forNewHome() {
    guard available else { return }
    var updated = shelf
    updated.forNewHome()
    do {
      try write(updated)
      revision += 1
      shelf = updated
    } catch { self.error = error.localizedDescription }
  }

  func homeForgotten() {
    delayed?.cancel()
    revision += 1
    lastIssue = nil
    keep(nil)
  }

  func delete(_ id: UUID) {
    var updated = shelf
    updated.lists.removeAll { $0.id == id }
    updated.dirty.remove(id)
    updated.deleted.insert(id)
    _ = commit(updated)
  }

  func sync() async {
    guard available, !syncing, Login.load() != nil else { return }
    syncing = true
    defer { syncing = false }
    do {
      repeat {
        let version = revision
        let request = PlaylistChanges(
          changes: lists.filter { shelf.dirty.contains($0.id) }, deleted: shelf.deleted,
          about: Self.shares ? .init(name: HomeJoin.deviceName, mixes: mixes()) : nil, house: house.version)
        let answer = try await HomeAPI.shared.playlists(listener: shelf.listener, changes: request)
        let result = answer.own
        try Task.checkCancellation()
        keep(answer.house)
        if version != revision { continue }
        guard Set(result.map(\.id)).count == result.count else {
          throw HomeError("Duplicate playlists in server response.")
        }
        if result != lists || pending {
          var updated = shelf
          updated.lists = result
          updated.dirty = []
          updated.deleted = []
          try write(updated)
          shelf = updated
        }
        lastIssue = nil
        break
      } while !Task.isCancelled
    } catch {
      if !Task.isCancelled { lastIssue = error.localizedDescription }
    }
  }
}

extension Library {
  func resolved(_ list: [Track]) -> [Track] {
    let fresh = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return list.map { fresh[$0.id] ?? $0 }
  }
}
