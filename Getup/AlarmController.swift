import AlarmKit
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// How the "can't just dismiss it" part works:
/// iOS always lets you press Stop on an AlarmKit alarm, so we make Stop pointless:
/// 1. The real repeating alarm is followed by a chain of one-shot backup alarms 30 s apart.
/// 2. Every Stop press runs StopIntent, which schedules yet another alarm 15 s later
///    (see ChainKeeper in Intents.swift), for as long as no code has been scanned.
/// Only scanning the registered QR/NFC code cancels everything.
@MainActor
@Observable
final class AlarmController {
    static let backupCount = 30
    static let backupInterval: TimeInterval = 30
    private static let weekdayMap: [Locale.Weekday] =
        [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

    @ObservationIgnored private let d = UserDefaults.standard

    var hour: Int { didSet { d.set(hour, forKey: "hour") } }
    var minute: Int { didSet { d.set(minute, forKey: "minute") } }
    /// Calendar weekday numbers: 1 = Sunday ... 7 = Saturday
    var weekdays: Set<Int> { didSet { d.set(Array(weekdays), forKey: "weekdays") } }
    var isArmed: Bool { didSet { d.set(isArmed, forKey: "armed") } }
    var keyHashes: [String] { didSet { d.set(keyHashes, forKey: "keys") } }
    var pendingFire: Date? { didSet { d.set(pendingFire, forKey: "pendingFire") } }
    var now = Date()
    var message: String?

    private var mainID: UUID
    private var backupIDs: [UUID] { didSet { d.set(backupIDs.map(\.uuidString), forKey: "backups") } }

    init() {
        hour = d.object(forKey: "hour") as? Int ?? 7
        minute = d.object(forKey: "minute") as? Int ?? 0
        weekdays = Set(d.array(forKey: "weekdays") as? [Int] ?? [2, 3, 4, 5, 6])
        isArmed = d.bool(forKey: "armed")
        keyHashes = d.stringArray(forKey: "keys") ?? []
        pendingFire = d.object(forKey: "pendingFire") as? Date
        backupIDs = (d.stringArray(forKey: "backups") ?? []).compactMap(UUID.init)
        if let s = d.string(forKey: "mainID"), let u = UUID(uuidString: s) {
            mainID = u
        } else {
            mainID = UUID()
            d.set(mainID.uuidString, forKey: "mainID")
        }
    }

    /// True once the wake time has passed and nobody has scanned yet.
    var needsScan: Bool {
        guard isArmed, let p = pendingFire else { return false }
        return now >= p
    }

    // MARK: Keys

    private func hash(_ payload: String) -> String {
        SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func addKey(_ payload: String) {
        let h = hash(payload)
        if !keyHashes.contains(h) { keyHashes.append(h) }
        message = "Registered."
    }

    func clearKeys() { keyHashes = [] }

    // MARK: Scheduling

    func nextOccurrence(after date: Date = Date()) -> Date {
        let cal = Calendar.current
        return weekdays.compactMap { wd in
            cal.nextDate(after: date,
                         matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: wd),
                         matchingPolicy: .nextTime)
        }.min() ?? date
    }

    func arm() async {
        guard !keyHashes.isEmpty else { message = "Register a QR code or NFC tag first."; return }
        guard !weekdays.isEmpty else { message = "Pick at least one day."; return }
        do {
            let auth = try await AlarmManager.shared.requestAuthorization()
            guard auth == .authorized else { message = "Allow alarms for Getup in Settings."; return }
            clearAll()
            let days = weekdays.sorted().map { Self.weekdayMap[$0 - 1] }
            let time = Alarm.Schedule.Relative.Time(hour: hour, minute: minute)
            let repeating = Alarm.Schedule.relative(.init(time: time, repeats: .weekly(days)))
            try await AlarmScheduling.submit(id: mainID, schedule: repeating)
            isArmed = true
            try await scheduleBackups(for: nextOccurrence())
            AudioAlarm.shared.arm(for: pendingFire ?? nextOccurrence())
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func disarm() {
        clearAll()
        isArmed = false
        pendingFire = nil
        AudioAlarm.shared.disarm()
    }

    private func scheduleBackups(for fire: Date) async throws {
        pendingFire = fire
        var ids: [UUID] = []
        for i in 1...Self.backupCount {
            let id = UUID()
            let when = fire.addingTimeInterval(Self.backupInterval * Double(i))
            try await AlarmScheduling.submit(id: id, schedule: .fixed(when))
            ids.append(id)
        }
        backupIDs = ids
    }

    private func cancelBackups() {
        for id in backupIDs { try? AlarmManager.shared.cancel(id: id) }
        backupIDs = []
    }

    private func clearAll() {
        try? AlarmManager.shared.cancel(id: mainID)
        cancelBackups()
        ChainKeeper.cancelAll()
    }

    private func silenceRinging() {
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        for a in alarms where a.state == .alerting { try? AlarmManager.shared.stop(id: a.id) }
    }

    /// Called when the app opens: restart the audio layer if the app was relaunched.
    func resume() {
        if isArmed, let p = pendingFire, !AudioAlarm.shared.isActive {
            AudioAlarm.shared.arm(for: p)
        }
    }

    // MARK: Dismissing

    /// Called with the raw payload from a QR scan ("qr:<text>") or NFC tap ("nfc:<uid>").
    func handleScan(_ payload: String) async {
        guard keyHashes.contains(hash(payload)) else {
            message = "That's not your code."
            return
        }
        guard needsScan else { return }
        // Move the due date into the future FIRST, so the Stop intent that fires when we
        // silence the ringing alarm sees "nothing due" and doesn't schedule another.
        let next = nextOccurrence()
        pendingFire = next
        AudioAlarm.shared.arm(for: next)  // also stops any ringing
        silenceRinging()
        cancelBackups()
        ChainKeeper.cancelAll()
        do {
            try await scheduleBackups(for: next)
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}
