import AVFoundation
import MediaPlayer
import UIKit

/// The "unsilenceable" layer. The app keeps a silent audio loop running in the background
/// (UIBackgroundModes = audio) so iOS leaves it alive overnight. At the wake time it swaps
/// to a loud looping alarm sound played by the app itself, and keeps forcing the system
/// volume back to max, so pressing the volume buttons does nothing useful.
/// Only AlarmController.handleScan (a correct QR/NFC scan) turns it off.
/// The AlarmKit alarms remain as a backup in case iOS kills the app overnight.
@MainActor
final class AudioAlarm {
    static let shared = AudioAlarm()

    private var silent: AVAudioPlayer?
    private var alarm: AVAudioPlayer?
    private var timer: Timer?
    private var fireDate: Date?
    private var volumeObs: NSKeyValueObservation?
    private var interruptionObs: NSObjectProtocol?
    private let volumeView = MPVolumeView(frame: CGRect(x: -3000, y: -3000, width: 1, height: 1))
    private(set) var isRinging = false

    var isActive: Bool { fireDate != nil }

    func arm(for fire: Date) {
        disarm()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            return
        }
        fireDate = fire
        silent = Self.player("silence")
        silent?.numberOfLoops = -1
        silent?.play()

        volumeObs = session.observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                if self?.isRinging == true { self?.forceMaxVolume() }
            }
        }
        interruptionObs = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in self?.resumeAudio() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Stops everything: the keep-alive loop and any ringing.
    func disarm() {
        isRinging = false
        alarm?.stop(); alarm = nil
        silent?.stop(); silent = nil
        timer?.invalidate(); timer = nil
        volumeObs = nil
        if let o = interruptionObs { NotificationCenter.default.removeObserver(o) }
        interruptionObs = nil
        fireDate = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tick() {
        guard let fire = fireDate else { return }
        if !isRinging {
            if Date() >= fire {
                ring()
            } else if silent?.isPlaying == false {
                silent?.play()
            }
            return
        }
        forceMaxVolume()
        if alarm?.isPlaying == false { alarm?.play() }
    }

    private func ring() {
        isRinging = true
        silent?.stop()
        alarm = Self.player("alarm")
        alarm?.numberOfLoops = -1
        alarm?.volume = 1
        alarm?.play()
        forceMaxVolume()
    }

    private func resumeAudio() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if isRinging { alarm?.play() } else { silent?.play() }
    }

    private func forceMaxVolume() {
        if volumeView.superview == nil {
            let window = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first
            window?.addSubview(volumeView)
        }
        volumeView.subviews.compactMap { $0 as? UISlider }.first?.value = 1.0
    }

    private static func player(_ name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return nil }
        let p = try? AVAudioPlayer(contentsOf: url)
        p?.prepareToPlay()
        return p
    }
}
