import SwiftUI

@MainActor
private final class TVShelf: ObservableObject {
  @Published var found: [TVDevice] = []
  @Published var looking = false
  @Published var linked = LinkedTVs().all
  private let finder = TVFinder()
  private var waiting: Task<Void, Never>?

  func look() {
    found = []
    looking = true
    finder.start { [weak self] in self?.found = $0 }
    waiting?.cancel()
    waiting = Task {
      do { try await Task.sleep(for: .seconds(4)) } catch { return }
      looking = false
    }
  }
  func stop() {
    waiting?.cancel()
    finder.stop()
  }
}

/// Settings, TV: the TVs to play on, and linking one with its code.
struct TVSettings: View {
  @ObservedObject var library: Library
  @ObservedObject var player: Player
  @StateObject private var shelf = TVShelf()
  @State private var code = ""
  @State private var trying = false
  @State private var fault = ""

  private var listed: [TVDevice] {
    var list = shelf.found + shelf.linked
    if let tv = player.television, !list.contains(where: { $0.id == tv.id }) { list.append(tv) }
    return list
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsHeading("Play on a TV")
      VStack(spacing: 0) {
        ForEach(listed) { tv in
          row(tv)
          SettingsRule()
        }
        HStack(spacing: 10) {
          if shelf.looking {
            ProgressView().controlSize(.small)
            Text("Looking for TVs…")
          } else {
            Text(shelf.found.isEmpty ? "No TV found in this Wi-Fi" : "Only TVs in this Wi-Fi are listed")
          }
          Spacer(minLength: 0)
          if !shelf.looking { SettingsPill("Look again", icon: "arrow.clockwise") { shelf.look() } }
        }.font(.system(size: 12.5)).foregroundStyle(.secondary).frame(minHeight: 54)
      }.panel()
      if !shelf.looking && shelf.found.isEmpty {
        // The system doesn't tell the app when it holds this back.
        #if targetEnvironment(macCatalyst)
        SettingsNote("Is your TV on? Then allow this app in System Settings, Privacy & Security, Local Network.")
        #else
        SettingsNote("Is your TV on? Then allow Local Network for this app in the Settings app, under Apps.")
        #endif
      }
      SettingsHeading("Link with TV code").padding(.top, 24)
      HStack(spacing: 8) {
        TextField("Code on the TV", text: $code).textFieldStyle(.plain).keyboardType(.numberPad)
          .padding(.leading, 15).frame(height: 38).onSubmit(link).accessibilityLabel("TV code")
        Button(action: link) {
          Text(trying ? "Linking…" : "Link").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 16).frame(height: 38).background(Color.pink.gradient, in: .capsule)
        }.buttonStyle(TouchFeedback()).disabled(trying || code.isEmpty).opacity(code.isEmpty ? 0.5 : 1)
      }
      .padding(5).background(.black.opacity(0.26), in: .capsule)
      .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.7) }
      if !fault.isEmpty { Text(fault).font(.system(size: 12.5)).foregroundStyle(.orange).padding(.top, 8).padding(.horizontal, 3) }
      SettingsNote("On the TV, open YouTube, then Settings, then Link with TV code. This works with any smart TV, console or TV stick.")
      SettingsNote("The video plays in the TV’s own YouTube app, with whatever ads YouTube shows there. Songs from your own files stay here.")
    }
    .onAppear { shelf.look() }
    .onDisappear { shelf.stop() }
  }

  private func row(_ tv: TVDevice) -> some View {
    let here = player.television?.id == tv.id, reaching = player.reaching == tv.id
    return HStack(spacing: 10) {
      Button {
        if !here { Task { await library.connectTV(tv) } }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "tv").font(.system(size: 18, weight: .semibold)).frame(width: 30)
          VStack(alignment: .leading, spacing: 3) {
            Text(tv.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Text(here ? "Playing here" : reaching ? "Connecting…" : tv.way == .cast ? "Google Cast" : "Linked with a code")
              .font(.system(size: 12.5)).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
          if here { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.pink) }
        }.contentShape(.rect)
      }.buttonStyle(.plain).disabled(player.reaching != nil).accessibilityAddTraits(here ? .isSelected : [])
      if here {
        SettingsPill("Disconnect") { player.leaveTV() }
      } else if reaching {
        ProgressView().controlSize(.small)
      } else if tv.way == .code {
        Button("Remove \(tv.name)", systemImage: "trash") {
          LinkedTVs().remove(tv)
          shelf.linked = LinkedTVs().all
        }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 34, height: 38)
      }
    }.padding(.vertical, 10).frame(minHeight: 58)
  }

  private func link() {
    guard !trying, !code.isEmpty else { return }
    trying = true
    fault = ""
    Task {
      defer { trying = false }
      do {
        let tv = try await TVSession.link(code)
        LinkedTVs().add(tv)
        shelf.linked = LinkedTVs().all
        code = ""
        await library.connectTV(tv)
      } catch let error as TVError {
        fault = error.localizedDescription
      } catch {
        fault = "Couldn’t reach YouTube. Check your connection and try again."
      }
    }
  }
}
