import AVFoundation
import Foundation

// Receive-only, music from the server. No microphone, screen capture or system mixer.
final class RoomOutput: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let audio = DispatchQueue(label: "home.music.output", qos: .userInitiated)
  private var session: URLSession?
  private var engine: AVAudioEngine?
  private var node: AVAudioPlayerNode?
  private var format: AVAudioFormat?
  private var pending = Data()
  private var queued = 0
  private var level: Float = 0.18
  private var active = false

  func volume(_ value: Double) {
    audio.async { self.level = Float(value); self.node?.volume = self.level }
  }

  func join(_ enabled: Bool) {
    audio.async {
      guard enabled != self.active else { return }
      self.active = enabled
      if enabled {
        self.open()
      } else {
        self.session?.invalidateAndCancel()
        self.session = nil
        self.reset()
      }
    }
  }

  private func reset() {
    node?.stop()
    engine?.stop()
    engine = nil
    node = nil
    format = nil
    pending.removeAll(keepingCapacity: true)
    queued = 0
  }

  private func open() {
    guard active, session == nil, let request = try? HomeAPI.shared.request("listen", timeout: 8) else { return }
    let config = URLSessionConfiguration.ephemeral
    config.allowsCellularAccess = false
    config.urlCache = nil
    let callbacks = OperationQueue()
    callbacks.maxConcurrentOperationCount = 1
    callbacks.underlyingQueue = audio
    let url = URLSession(configuration: config, delegate: self, delegateQueue: callbacks)
    session = url
    url.dataTask(with: request).resume()
  }

  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    HomeAPI.shared.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    let ok = session === self.session && (response as? HTTPURLResponse)?.statusCode == 200
      && response.mimeType == "application/vnd.ymusic.pcm"
    completionHandler(ok ? .allow : .cancel)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard session === self.session else { return }
    session.finishTasksAndInvalidate()
    self.session = nil
    reset()
    if active { audio.asyncAfter(deadline: .now()+1.2) { self.open() } }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard session === self.session, active else { return }
    pending.append(data)
    while pending.count >= 12 {
      let (count,rate,channels) = pending.withUnsafeBytes { bytes in
        (Int(bytes.loadUnaligned(as: UInt32.self)),Int(bytes.loadUnaligned(fromByteOffset: 4,as: UInt32.self)),
         Int(bytes.loadUnaligned(fromByteOffset: 8,as: UInt32.self)))
      }
      if count == 0 { pending.removeFirst(12); continue }
      guard count <= 65520, (8000...192000).contains(rate), (1...2).contains(channels),
            count % (2*channels) == 0 else { dataTask.cancel(); return }
      guard pending.count >= count+12 else { return }
      do {
        if pending.count < rate*channels/2+count+12 {
          try play(pending.dropFirst(12).prefix(count), rate: rate, channels: channels)
        }
      } catch { dataTask.cancel(); return }
      pending.removeFirst(12+count)
    }
  }

  private func play(_ samples: Data, rate: Int, channels: Int) throws {
    if format?.sampleRate != Double(rate) || format?.channelCount != UInt32(channels) || engine?.isRunning != true {
      node?.stop()
      engine?.stop()
      queued = 0
      #if !targetEnvironment(macCatalyst)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: [.mixWithOthers])
      try session.setActive(true)
      #endif
      let graph = AVAudioEngine()
      let player = AVAudioPlayerNode()
      guard let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(rate),channels: UInt32(channels)) else { return }
      graph.attach(player)
      graph.connect(player,to:graph.mainMixerNode,format:fmt)
      try graph.start()
      player.volume = level
      player.play()
      engine = graph
      node = player
      format = fmt
    }
    let frames = samples.count / (2*channels)
    guard queued < rate/5, let node, let format,
          let buffer = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: UInt32(frames)),
          let planes = buffer.floatChannelData else { return }
    buffer.frameLength = UInt32(frames)
    samples.withUnsafeBytes { raw in
      for i in 0..<frames {
        for c in 0..<channels {
          planes[c][i] = Float(raw.loadUnaligned(fromByteOffset: (i*channels+c)*2,as: Int16.self))/32768
        }
      }
    }
    queued += frames
    node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self,weak node] _ in
      guard let self, let node else { return }
      self.audio.async { if self.node === node { self.queued = max(0,self.queued-frames) } }
    }
  }
}
