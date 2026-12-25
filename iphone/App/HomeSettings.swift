import SwiftUI

/// The home: what plays there, where this device plays, and the connection itself.
struct HomeSettings: View {
  @ObservedObject var library: Library
  @ObservedObject var room: Speakers
  @ObservedObject var nearby: Nearby
  @FocusState private var typing: Bool
  @AppStorage("sharedNotices") private var shared = true
  @AppStorage(PlaylistStore.sharesKey) private var shares = true
  @AppStorage("host") private var host = HomeAPI.defaultHost
  @AppStorage("pairedHomeName") private var homeName = Edition.home
  private var paired: Bool { Edition.knowsHome || nearby.paired }
  @State private var password = ""
  @State private var open = false
  @State private var trying = false
  @State private var forgetting = false
  @State private var level: Double?
  /// Whether new devices need a code. Unknown on a home that is too old for it, or that only lets this device listen.
  @State private var guarded: Bool?
  @State private var choosing = false
  @State private var newCode = ""
  @State private var codeFault: String?
  private var state: Status? { room.snapshot }
  private var online: Bool { library.online && state != nil }
  private var current: Track? { room.current(library) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let home = nearby.offered {
        SettingsLine(label: home.name, detail: home.open ? "In this network" : "In this network · Needs its setup code") {
          SettingsPill(nearby.joining ? "Joining…" : "Join") { library.join(home) }.disabled(nearby.joining)
        }.panel().padding(.bottom, 20)
      }
      if paired { known } else { invitation }
    }
    .onChange(of: nearby.wantsCode, initial: true) { _, wanted in
      guard wanted else { return }
      nearby.wantsCode = false
      open = true
      // Once the section is in place
      Task {
        try? await Task.sleep(for: .milliseconds(450))
        typing = true
      }
    }
  }

  // MARK: Without a home
  private var invitation: some View {
    VStack(spacing: 0) {
      Image(systemName: "hifispeaker.2.fill").font(.system(size: 30, weight: .semibold))
        .frame(width: 74, height: 74).background(Color.teal.gradient, in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.top, 14).padding(.bottom, 16)
      Text("One queue for the whole house").font(.system(size: 20, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
      Text("\(Edition.name) works on its own. If you like, run \(Edition.name) Home on a computer that stays on, and everyone at home can add songs and hear them on the same speakers.")
        .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.horizontal, 10).padding(.bottom, 20)
      code("Setup code", action: "Connect")
      SettingsNote("\(Edition.name) Home prints the code. Favourites and playlists are then shared with that home.")
    }.frame(maxWidth: .infinity)
  }
  private func code(_ hint: String, action: String) -> some View {
    HStack(spacing: 8) {
      SecureField(hint, text: $password).focused($typing).textFieldStyle(.plain).padding(.leading, 15).frame(height: 38).onSubmit(connect)
      Button(action: connect) {
        Text(trying ? "Connecting…" : action).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
          .padding(.horizontal, 16).frame(height: 38).background(Color.pink.gradient, in: .capsule)
      }.buttonStyle(TouchFeedback()).disabled(trying || (!paired && password.isEmpty)).opacity(!paired && password.isEmpty ? 0.5 : 1)
    }
    .padding(5).background(.black.opacity(0.26), in: .capsule)
    .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.7) }
  }

  // MARK: With one
  @ViewBuilder private var known: some View {
    SettingsHeading("At home")
    playing
    SettingsHeading("Play on").padding(.top, 24)
    SettingsSwitch(
      options: Output.allCases.map { ($0, $0 == .automatic ? "Automatic" : $0 == .home ? "Home" : "This \(SettingsPane.device)") },
      value: library.route
    ) { target in Task { await library.select(target) } }
    SettingsNote("Automatic plays at home while the server is near, and here when it isn’t. After half an hour of silence here, new music goes home again.")
    if state?.multiroom == true {
      SettingsHeading("Listen together").padding(.top, 24)
      VStack(spacing: 0) {
        SettingsChoice(
          label: "Play here too", detail: "Only the server’s music plays here · \(state?.listeners ?? 0) joined", on: $library.joined
        ).disabled(library.remoteTrack == nil && !library.joined)
        if library.joined {
          Slider(value: $library.hereVolume, in: 0...1).tint(.white).padding(.bottom, 14).accessibilityLabel("Music volume here")
        }
      }.panel()
    }
    SettingsHeading("Connection").padding(.top, 24)
    VStack(spacing: 0) {
      SettingsChoice(label: "Tell me when someone adds a song", on: $shared)
      SettingsRule()
      SettingsChoice(label: "Show my playlists to everyone here", detail: "They can play them, not change them", on: $shares)
        .onChange(of: shares) { Task { await library.playlists.sync() } }
      SettingsRule()
      SettingsLine(label: homeName, detail: online ? host : "Not in reach right now") {
        SettingsPill(trying ? "Connecting…" : "Reconnect", icon: "arrow.clockwise", action: connect).disabled(trying)
      }
      SettingsRule()
      if let guarded {
        SettingsLine(
          label: "Code for new devices",
          detail: guarded ? "Asked once, when a device joins" : "Off · Everyone in this network can join"
        ) {
          HStack(spacing: 7) {
            if guarded { SettingsPill("Turn off") { change(.off) } }
            SettingsPill(guarded ? "Change" : "Set a code") {
              codeFault = nil
              choosing = true
            }
          }
        }
        SettingsRule()
      }
      SettingsLine(label: Edition.homeSpeakers, detail: speakers) { AirPlay().frame(width: 44, height: 44) }
      if nearby.paired {
        SettingsRule()
        SettingsLine(label: "Forget this home", detail: "Playlists and favourites stay") {
          SettingsPill("Forget") { forgetting = true }
        }
      }
    }.panel()
    .confirmationDialog(
      "Forget \(homeName)? Its songs leave your library. Songs saved here stay.", isPresented: $forgetting,
      titleVisibility: .visible
    ) {
      Button("Forget", role: .destructive) { library.forgetHome() }
    }
    .task(id: online) { if online { guarded = try? await HomeAPI.shared.joinCode() } }
    .alert("A code for \(homeName)", isPresented: $choosing) {
      TextField("Code", text: $newCode).textInputAutocapitalization(.never).autocorrectionDisabled()
      Button("Cancel", role: .cancel) { newCode = "" }
      Button("Save") { change(.set(newCode)) }
    } message: {
      Text(codeFault ?? "4 to 32 letters or digits. New devices type it once. Those that joined before stay connected.")
    }
    Button { withAnimation(.smooth(duration: 0.25)) { open.toggle() } } label: {
      HStack(spacing: 6) {
        Text("Change the connection")
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
      }.font(.system(size: 13.5, weight: .medium)).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(.rect)
    }.buttonStyle(.plain).padding(.leading, 3)
    if open {
      VStack(alignment: .leading, spacing: 11) {
        code("Setup code", action: "Connect")
        SettingsNote("Pairing shares your favourites and pending imports with that home.")
      }
    }
  }
  private func change(_ wish: HomeAPI.JoinCode) {
    Task {
      do {
        guarded = try await HomeAPI.shared.joinCode(wish)
        newCode = ""
        if case .set = wish {
          library.player.show(
            MusicNotice(title: "\(homeName) has a code", detail: "New devices are asked for it once", icon: "checkmark"))
        }
      } catch {
        guard case .set = wish else {
          library.player.show(
            MusicNotice(title: "The code is still on", detail: error.localizedDescription, icon: MusicNotice.warning))
          return
        }
        codeFault = error.localizedDescription
        // Once the question before has closed
        try? await Task.sleep(for: .milliseconds(450))
        choosing = true
      }
    }
  }
  private var speakers: String {
    return "Over AirPlay"
  }
  private var playing: some View {
    VStack(spacing: 14) {
      HStack(spacing: 13) {
        if let song = current {
          Cover(track: song, radius: 13).frame(width: 58, height: 58)
        } else {
          Image(systemName: "hifispeaker.2.fill").font(.title2).frame(width: 58, height: 58)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 14))
        }
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 5) {
            Circle().fill(online ? Color.mint : Color.orange).frame(width: 7, height: 7)
            Text(online ? homeName : "Server offline").font(.system(size: 13, weight: .semibold))
              .foregroundStyle(online ? Color.mint : Color.orange)
          }
          Text(current?.title ?? (online ? "Ready to play" : "Connect at home")).font(.system(size: 17, weight: .semibold))
          Text(current?.artist ?? "Home audio").font(.system(size: 13)).foregroundStyle(.secondary)
        }.lineLimit(1)
        Spacer(minLength: 0)
        if current != nil && online {
          Button { room.command(library, state?.playing == true ? "stop" : "start") } label: {
            GlassIcon(icon: state?.playing == true ? "pause.fill" : "play.fill")
          }.accessibilityLabel("Play or pause at home").disabled(room.busy).buttonStyle(TouchFeedback())
        }
      }
      if let state, online {
        HStack(spacing: 10) {
          Image(systemName: "speaker.fill").font(.footnote).foregroundStyle(.secondary)
          Slider(
            value: Binding(get: { level ?? state.gain }, set: { level = $0 }), in: 0...1,
            onEditingChanged: { editing in
              if !editing, let v = level {
                room.command(library, "setGain", ["gain": v])
                level = nil
              }
            }
          ).tint(.white).accessibilityLabel("Home volume")
          Image(systemName: "speaker.wave.3.fill").font(.footnote).foregroundStyle(.secondary)
          Text("\(Int(((level ?? state.gain) * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
        }
      }
    }.padding(.vertical, 15).panel()
  }

  private func connect() {
    guard !trying else { return }
    trying = true
    Task {
      defer { trying = false }
      do {
        if !password.isEmpty {
          let code = password.trimmingCharacters(in: .whitespacesAndNewlines)
          let login = try code.hasPrefix("home1.") ? HomeSetup.read(code) :
            Login(username: "iphone", password: password, server: Login.load()?.server)
          try await library.pairHome(login)
          if let profile = login.server { library.adopt(profile) }
          password = ""
          nearby.paired = true
        }
        let latest = try await library.api.control("status")
        library.receiveSpeakerState(latest)
        library.player.show(
          MusicNotice(title: "Connected", detail: homeName, icon: "checkmark"))
        await library.refresh()
      } catch {
        library.player.show(
          MusicNotice(
            title: "Couldn’t connect", detail: (error as? HomeError)?.message ?? "Check the address and pairing",
            icon: "wifi.exclamationmark", action: "Retry", run: connect))
      }
    }
  }
}
