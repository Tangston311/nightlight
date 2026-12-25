import AVFoundation

/// Plays silence, mixed under other audio, so iOS doesn't suspend the app.
///
/// This is the same approach other home-built follower apps use. It is fine for an
/// app you install yourself, but the App Store does not allow it. Games, calls and
/// timers can interrupt it, which is why the no-data warning exists.
@MainActor
final class BackgroundKeeper {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []

    func start() {
        if player?.isPlaying == true { return }
        observe()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                player = try AVAudioPlayer(data: Self.silence)
                player?.numberOfLoops = -1
            }
            player?.play()
        } catch {
            // The next check tries again.
            player = nil
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard player != nil else { return }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            Task { @MainActor in self?.start() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.player = nil
                self?.start()
            }
        })
    }

    private static let silence = Samples.wav([Float](repeating: 0, count: 80_000), rate: 8_000)
}
