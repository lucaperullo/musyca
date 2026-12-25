import AVFoundation
import CoreAudio
import MediaToolbox
import SwiftUI

/// How loud the singer is, in whatever plays. The engine takes the singer out of the songs it plays itself, a song
/// in a file gets a `SongTap` in AVPlayer, and what sounds at home the home changes.
@MainActor
final class Singer: ObservableObject {
  static let shared = Singer()
  /// Whether the voice is turned down at all, and to what
  @Published private(set) var on = false
  @Published private(set) var level = 0.0
  /// Being looked for in this song; found; or this device can't
  enum Search { case off, looking, found, failed }
  @Published private(set) var search = Search.off
  /// The home the music sounds at, and how loud the singer is there
  private(set) var home: ((Double) -> Void)?
  private var watchers = 0
  private var before: (on: Bool, level: Double)?
  private var watch: Task<Void, Never>?

  let possible: Bool
  private init() {
    let model = Bundle.main.path(forResource: "sing", ofType: "bin")
    if let model { sing_model(model) }
    possible = model != nil
  }

  var heard: Double { on ? level : 1 }

  func toggle() { set(on: !on, level: level) }
  func set(_ value: Double) { set(on: true, level: value) }
  private func set(on: Bool, level: Double) {
    self.on = on
    self.level = min(1, max(0, level))
    push()
  }
  private func push() {
    // At home the engine here has nothing to do.
    sing_set(home == nil ? Float(heard) : 1, home == nil && watchers > 0 ? 1 : 0)
    home?(heard)
    follow()
  }

  /// Lyrics are on the screen: looking for the voice now makes it go at once when it is turned down.
  func lyrics(shown: Bool) {
    watchers += shown ? 1 : -1
    sing_set(home == nil ? Float(heard) : 1, home == nil && watchers > 0 ? 1 : 0)
    follow()
  }

  /// The music sounds somewhere else now. What the listener chose goes along; what a home already does shows here.
  func moved(to home: ((Double) -> Void)?, there: Double?) {
    let was = self.home != nil
    self.home = home
    if home != nil, let there, there < 0.995 {
      heardAtHome(there)
      sing_set(1, 0)
    } else if home != nil || was {
      if home != nil && !on { sing_set(1, 0); return }
      push()
    }
  }
  /// Someone changed it at home, here or on another device.
  func heardAtHome(_ value: Double) {
    guard home != nil, abs(value - heard) > 0.005 else { return }
    on = value < 0.995
    if on { level = value }
  }

  /// The karaoke stage opens with the singer as quiet as can be, and gives everything back when it closes.
  func stage(open: Bool) {
    if open {
      guard before == nil else { return }
      before = (on, level)
      set(on: true, level: 0)
    } else if let before {
      self.before = nil
      set(on: before.on, level: before.level)
    }
  }

  private func follow() {
    watch?.cancel()
    guard home == nil, on || watchers > 0 else {
      if search != .off { search = .off }
      return
    }
    watch = Task { [weak self] in
      while !Task.isCancelled {
        let now: Search = switch sing_state() {
        case 2: .found
        case 1: .looking
        case 0: .off
        default: .failed
        }
        guard let self else { return }
        if self.search != now { self.search = now }
        try? await Task.sleep(for: .milliseconds(300))
      }
    }
  }
}

/// Takes the singer out of a song that AVPlayer plays from a file. A second reader looks ahead in the same file.
final class SongTap: @unchecked Sendable {
  private var sing: OpaquePointer?
  private let file: URL
  private var rate = 44100.0
  private var gone: Float = 0
  private var pcm: [Int16] = []
  private var voice: [Int16] = []
  private var next = -1.0
  /// Only the thread that looks ahead
  private var asset: (AVURLAsset, AVAssetTrack)?

  private init(_ file: URL) { self.file = file }
  /// The engine's thread may be reading for us right now and holds on to this object while it does. So this waits
  /// for that thread, on one of its own. Ending it in `deinit` could happen on that very thread.
  private static func end(_ tap: Unmanaged<SongTap>) {
    let me = Int(bitPattern: tap.toOpaque())
    DispatchQueue.global(qos: .utility).async {
      let tap = Unmanaged<SongTap>.fromOpaque(UnsafeRawPointer(bitPattern: me)!)
      sing_destroy(tap.takeUnretainedValue().sing)
      tap.release()
    }
  }

  /// The way through the tap, for an item that plays this file
  static func mix(_ file: URL) async -> AVAudioMix? {
    guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .audio).first else { return nil }
    let tap = SongTap(file)
    tap.sing = sing_create({ me, start, seconds, rate, out, room in
      Unmanaged<SongTap>.fromOpaque(me!).takeUnretainedValue().read(start, seconds, rate!, out!, Int(room))
    }, Unmanaged.passUnretained(tap).toOpaque())
    var calls = MTAudioProcessingTapCallbacks(
      version: kMTAudioProcessingTapCallbacksVersion_0,
      clientInfo: Unmanaged.passRetained(tap).toOpaque(),
      init: { _, info, storage in storage.pointee = info },
      finalize: { SongTap.end(Unmanaged<SongTap>.fromOpaque(MTAudioProcessingTapGetStorage($0))) },
      prepare: { tap, most, format in
        let me = Unmanaged<SongTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        me.prepare(Int(most), format.pointee)
      },
      unprepare: nil,
      process: { tap, count, _, buffers, done, flags in
        var time = CMTimeRange.invalid
        guard MTAudioProcessingTapGetSourceAudio(tap, count, buffers, flags, &time, done) == noErr else { return }
        let me = Unmanaged<SongTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        me.process(buffers, Int(done.pointee), time.start.seconds)
      })
    var made: MTAudioProcessingTap?
    guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PostEffects, &made) == noErr,
      let made
    else {
      end(Unmanaged.passUnretained(tap))
      return nil
    }
    let input = AVMutableAudioMixInputParameters(track: track)
    input.audioTapProcessor = made
    let mix = AVMutableAudioMix()
    mix.inputParameters = [input]
    return mix
  }

  private var plain = false
  private func prepare(_ most: Int, _ format: AudioStreamBasicDescription) {
    plain = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
      && format.mBitsPerChannel == 32
    rate = format.mSampleRate
    pcm = [Int16](repeating: 0, count: most * 2)
    voice = pcm
    sing_song(sing, 0)
    next = -1
  }

  private func process(_ list: UnsafeMutablePointer<AudioBufferList>, _ frames: Int, _ at: Double) {
    let buffers = UnsafeMutableAudioBufferListPointer(list)
    let channels = min(2, buffers.count)
    guard plain, frames > 0, channels > 0, at.isFinite, frames * channels <= pcm.count,
      let left = buffers[0].mData?.assumingMemoryBound(to: Float.self)
    else { return }
    // Another place in the song: nothing sounds yet, so there is a moment to find the singer there first.
    if next >= 0 && abs(at - next) > 0.05 { sing_seek(sing) }
    next = at + Double(frames) / rate
    let right = channels == 2 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
    pcm.withUnsafeMutableBufferPointer { pcm in
      voice.withUnsafeMutableBufferPointer { voice in
        for i in 0..<frames {
          pcm[i * channels] = Int16(max(-1, min(1, left[i])) * 32767)
          if let right { pcm[i * channels + 1] = Int16(max(-1, min(1, right[i])) * 32767) }
        }
        sing_voice(sing, at, Int32(rate), Int32(channels), pcm.baseAddress, voice.baseAddress, Int32(frames))
        var parts: [UnsafeMutablePointer<Float>?] = [left, right]
        sing_mix_float(&gone, &parts, voice.baseAddress, Int32(frames), Int32(channels), Int32(rate))
      }
    }
  }

  private func read(_ start: Double, _ seconds: Double, _ rate: UnsafeMutablePointer<Int32>, _ out: UnsafeMutablePointer<Int16>, _ room: Int) -> Int32 {
    if asset == nil {
      let song = AVURLAsset(url: file)
      let wait = DispatchSemaphore(value: 0)
      nonisolated(unsafe) var found: AVAssetTrack?
      song.loadTracks(withMediaType: .audio) { tracks, _ in
        found = tracks?.first
        wait.signal()
      }
      wait.wait()
      guard let found else { return 0 }
      asset = (song, found)
    }
    guard let (song, track) = asset, let reader = try? AVAssetReader(asset: song) else { return 0 }
    rate.pointee = Int32(self.rate)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: self.rate, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
      ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: start, preferredTimescale: 1_000_000), duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000))
    guard reader.startReading() else { return 0 }
    var filled = 0
    while filled < room, let sample = output.copyNextSampleBuffer() {
      let count = CMSampleBufferGetNumSamples(sample)
      guard count > 0, let block = CMSampleBufferGetDataBuffer(sample) else { continue }
      let at = Int(((CMSampleBufferGetPresentationTimeStamp(sample).seconds - start) * self.rate).rounded())
      let skip = max(0, -at)
      let many = min(count - skip, room - max(0, at))
      guard many > 0 else { continue }
      CMBlockBufferCopyDataBytes(block, atOffset: skip * 4, dataLength: many * 4, destination: out + max(0, at) * 2)
      filled = max(filled, max(0, at) + many)
    }
    reader.cancelReading()
    return Int32(filled)
  }
}

/// The singer's volume: a tap turns it down, and up and down it can be drawn to where one likes it.
struct SingerControl: View {
  @ObservedObject private var singer = Singer.shared
  var height: CGFloat = 176
  @State private var from: Double?
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var searching: Bool { singer.on && singer.search == .looking }

  var body: some View {
    let on = singer.on
    let knob: CGFloat = 48
    ZStack(alignment: .bottom) {
      if on {
        // How much of the singer is heard, from the bottom up
        Rectangle().fill(.white.opacity(0.92))
          .frame(height: knob + (height - knob) * singer.level)
      }
      Image(systemName: "music.mic")
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(on ? Color.black.opacity(0.82) : .white)
        .symbolEffect(.pulse, isActive: searching && !reduced)
        .frame(width: knob, height: knob)
    }
    .frame(width: knob, height: on ? height : knob, alignment: .bottom)
    .background(.white.opacity(on ? 0.16 : 0.12))
    .clipShape(.capsule)
    .contentShape(.capsule)
    .overlay { Capsule().stroke(.white.opacity(0.14), lineWidth: 0.7) }
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          guard singer.on, abs(value.translation.height) > 4 || from != nil else { return }
          let start = from ?? singer.level
          from = start
          singer.set(start - value.translation.height / (height - knob))
        }
        .onEnded { value in
          let moved = from != nil
          from = nil
          if !moved && abs(value.translation.height) < 8 && abs(value.translation.width) < 24 { singer.toggle() }
        })
    .animation(reduced ? .easeOut(duration: 0.12) : .spring(duration: 0.36, bounce: 0.18), value: on)
    .animation(from == nil ? .smooth(duration: 0.2) : nil, value: singer.level)
    .sensoryFeedback(.impact(weight: .light), trigger: on)
    .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: on && (singer.level <= 0 || singer.level >= 1)) { _, end in end }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Singer’s volume")
    .accessibilityValue(on ? "\(Int((singer.level * 100).rounded())) percent" : "Full")
    .accessibilityHint("Double-tap to turn the singer down or back up")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { singer.toggle() }
    .accessibilityAdjustableAction { singer.set(singer.heard + ($0 == .increment ? 0.1 : -0.1)) }
    #if targetEnvironment(macCatalyst)
    .help(on ? "Singer’s volume. Click to bring the singer back" : "Turn the singer down")
    #endif
  }
}

extension Library {
  /// Whether the singer of this song can be turned down where it sounds
  var singerCanBeTurnedDown: Bool {
    guard let song = current, !song.episode, player.television == nil else { return false }
    return remoteTrack != nil ? status?.voice != nil : Singer.shared.possible
  }
  func tellSinger() {
    guard remoteTrack != nil, status?.voice != nil else { return Singer.shared.moved(to: nil, there: nil) }
    Singer.shared.moved(to: { [weak self] in self?.homeSinger($0) }, there: status?.voice)
  }
  /// While the slider is drawn many values come by: one is on its way, and of the others only the last follows.
  private func homeSinger(_ value: Double) {
    let first = voiceWanted == nil
    voiceWanted = value
    guard first else { return }
    Task {
      while let value = voiceWanted {
        do { receiveSpeakerState(try await api.control("setVoice", ["voice": value])) } catch {
          problem = error.localizedDescription
          voiceWanted = nil
          return
        }
        if voiceWanted == value { voiceWanted = nil }
      }
    }
  }
}
