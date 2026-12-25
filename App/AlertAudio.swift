import AVFoundation

/// Finds, imports, speaks and previews alert sounds.
enum AlertAudio {
    enum ImportError: LocalizedError {
        case unreadable
        var errorDescription: String? {
            "That file couldn't be read as audio. Try an MP3, M4A, WAV or AIFF file that isn't copy-protected."
        }
    }

    static var all: [AlertSound] { AlertSound.builtIn + SharedStore.customSounds }

    static func sound(_ id: String) -> AlertSound? { all.first { $0.id == id } }

    /// iOS looks here for sounds that aren't part of the app itself.
    private static let folder: URL = {
        let url = URL.libraryDirectory.appending(path: "Sounds", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func url(_ sound: AlertSound) -> URL? {
        let url = sound.intensity == .custom
            ? folder.appending(path: sound.fileName)
            : Bundle.main.url(forResource: sound.id, withExtension: "wav")
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    // MARK: Importing

    static func importSound(from source: URL) throws -> AlertSound {
        let opened = source.startAccessingSecurityScopedResource()
        defer { if opened { source.stopAccessingSecurityScopedResource() } }

        let samples = Samples.normalized(Samples.trimmed(try read(source, seconds: 30), seconds: Samples.maxSeconds))
        guard samples.count > Int(Samples.rate / 10) else { throw ImportError.unreadable }
        let sound = AlertSound(id: "custom-" + UUID().uuidString,
                               name: source.deletingPathExtension().lastPathComponent,
                               intensity: .custom,
                               seconds: max(1, Int((Double(samples.count) / Samples.rate).rounded())))
        try write(samples, to: sound.fileName)
        SharedStore.customSounds.append(sound)
        return sound
    }

    static func delete(_ sound: AlertSound) {
        guard sound.intensity == .custom else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: sound.fileName))
        SharedStore.customSounds.removeAll { $0.id == sound.id }
    }

    /// Mono samples at the app's rate, reading no more than `seconds`.
    private static func read(_ url: URL, seconds: Double) throws -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { throw ImportError.unreadable }
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), seconds * format.sampleRate))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              (try? file.read(into: buffer, frameCount: frames)) != nil else { throw ImportError.unreadable }
        return Samples.resample(mono(buffer), from: format.sampleRate)
    }

    static func mono(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return [] }
        let interleaved = buffer.format.isInterleaved
        func mix(_ sample: (Int, Int) -> Float) -> [Float] {
            (0..<frames).map { frame in
                (0..<channels).reduce(Float(0)) { sum, channel in
                    sum + (interleaved ? sample(0, frame * channels + channel) : sample(channel, frame))
                } / Float(channels)
            }
        }
        if let data = buffer.floatChannelData { return mix { data[$0][$1] } }
        if let data = buffer.int16ChannelData { return mix { Float(data[$0][$1]) / 32_768 } }
        if let data = buffer.int32ChannelData { return mix { Float(data[$0][$1]) / 2_147_483_648 } }
        return []
    }

    private static func write(_ samples: [Float], to name: String) throws {
        // Must stay readable while the phone is locked, or iOS plays its default sound.
        try Samples.wav(samples).write(to: folder.appending(path: name),
                                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Preparing an alert

    /// The file name iOS should play, or nil for the system default.
    static func fileName(for style: AlertStyle, kind: AlertKind, saying text: String) async -> String? {
        let chosen = sound(style.soundID).flatMap { url($0) == nil ? nil : $0 }
            ?? sound(AlertStyle.standard(kind).soundID)
        guard style.speaks, let voice = await SpeechRenderer.shared.render(text) else { return chosen?.fileName }

        // A short burst of the chosen sound, then the reading, said twice.
        var samples: [Float] = []
        if let chosen, let url = url(chosen), let tone = try? read(url, seconds: 6) {
            samples = Samples.trimmed(tone, seconds: 5)
        }
        let pause = [Float](repeating: 0, count: Int(0.5 * Samples.rate))
        let spoken = Samples.normalized(voice)
        samples += pause + spoken + pause + spoken
        let name = "spoken-\(Int(Date.now.timeIntervalSince1970)).wav"
        removeOldSpeech()
        do {
            try write(Samples.trimmed(samples, seconds: Samples.maxSeconds), to: name)
            return name
        } catch {
            return chosen?.fileName
        }
    }

    private static func removeOldSpeech() {
        let hourAgo = Int(Date.now.timeIntervalSince1970) - 3600
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            guard name.hasPrefix("spoken-"), let time = Int(name.dropFirst(7).dropLast(4)), time < hourAgo else { continue }
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}

/// Turns text into samples, so the voice can be part of the notification's sound
/// and play even when the phone is locked.
final class SpeechRenderer: @unchecked Sendable {
    static let shared = SpeechRenderer()
    private let synthesizer = AVSpeechSynthesizer()

    /// Collects audio from the synthesizer's own thread and finishes exactly once.
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var rate = 0.0
        private var continuation: CheckedContinuation<[Float]?, Never>?

        init(_ continuation: CheckedContinuation<[Float]?, Never>) { self.continuation = continuation }

        func add(_ buffer: AVAudioPCMBuffer) {
            lock.withLock {
                rate = buffer.format.sampleRate
                samples += AlertAudio.mono(buffer)
            }
        }

        func finish(success: Bool) {
            let (waiting, result): (CheckedContinuation<[Float]?, Never>?, [Float]?) = lock.withLock {
                defer { continuation = nil }
                return (continuation, success && !samples.isEmpty ? Samples.resample(samples, from: rate) : nil)
            }
            waiting?.resume(returning: result)
        }
    }

    /// Returns nil if speech isn't ready within five seconds. The alert then sounds without it.
    func render(_ text: String) async -> [Float]? {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.46
        return await withCheckedContinuation { continuation in
            let collector = Collector(continuation)
            synthesizer.write(utterance) { @Sendable buffer in
                if let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 {
                    collector.add(buffer)
                } else {
                    collector.finish(success: true)
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { collector.finish(success: false) }
        }
    }
}

/// Plays sounds inside the settings screens.
@MainActor
@Observable
final class SoundPreview {
    private(set) var playingID: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ending: Task<Void, Never>?

    func toggle(_ sound: AlertSound) {
        if playingID == sound.id { stop() } else if let url = AlertAudio.url(sound) { play(url, id: sound.id) }
    }

    /// Plays exactly what the alert would, including the voice.
    func playAlert(_ kind: AlertKind, settings: AlertSettings) async {
        let example = GlucoseReading(value: kind.isLowSide ? settings.low - 5 : settings.high + 10,
                                     trend: kind.isLowSide ? .fortyFiveDown : .fortyFiveUp, date: .now)
        let text = AlertEngine.spokenText(kind, example, unit: settings.unit)
        guard let name = await AlertAudio.fileName(for: settings.style(kind), kind: kind, saying: text) else { return }
        let url = name.hasPrefix("spoken-") || name.hasPrefix("custom-")
            ? URL.libraryDirectory.appending(path: "Sounds/\(name)")
            : Bundle.main.bundleURL.appending(path: name)
        play(url, id: "alert")
    }

    private func play(_ url: URL, id: String) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        self.player = player
        player.play()
        playingID = id
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(player.duration))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        ending?.cancel()
        player?.stop()
        player = nil
        playingID = nil
    }
}
