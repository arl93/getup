import AlarmKit
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// How the "can't just dismiss it" part works:
/// iOS always lets you press Stop on an AlarmKit alarm. So we schedule the real
/// repeating alarm PLUS a chain of one-shot backup alarms 1 minute apart after it.
/// Pressing Stop only silences one of them; the next rings a minute later.
/// The chain is cancelled only when the registered QR/NFC code is scanned.
@MainActor
@Observable
final class AlarmController {
    static let backupCount = 20
    static let backupInterval: TimeInterval = 60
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
            try await submit(id: mainID, schedule: repeating)
            isArmed = true
            try await scheduleBackups(for: nextOccurrence())
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func disarm() {
        clearAll()
        isArmed = false
        pendingFire = nil
    }

    private func scheduleBackups(for fire: Date) async throws {
        pendingFire = fire
        var ids: [UUID] = []
        for i in 1...Self.backupCount {
            let id = UUID()
            let when = fire.addingTimeInterval(Self.backupInterval * Double(i))
            try await submit(id: id, schedule: .fixed(when))
            ids.append(id)
        }
        backupIDs = ids
    }

    private func submit(id: UUID, schedule: Alarm.Schedule) async throws {
        let alert = AlarmPresentation.Alert(
            title: "Get up!",
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"),
            secondaryButton: AlarmButton(text: "Scan", textColor: .white, systemImageName: "qrcode.viewfinder"),
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<GetupMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: GetupMetadata(),
            tintColor: .orange
        )
        let config = AlarmManager.AlarmConfiguration<GetupMetadata>.alarm(
            schedule: schedule,
            attributes: attributes,
            secondaryIntent: OpenScannerIntent(),
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
    }

    private func cancelBackups() {
        for id in backupIDs { try? AlarmManager.shared.cancel(id: id) }
        backupIDs = []
    }

    private func clearAll() {
        try? AlarmManager.shared.cancel(id: mainID)
        cancelBackups()
    }

    private func silenceRinging() {
        let alarms = (try? AlarmManager.shared.alarms) ?? []
        for a in alarms where a.state == .alerting { try? AlarmManager.shared.stop(id: a.id) }
    }

    // MARK: Dismissing

    /// Called with the raw payload from a QR scan ("qr:<text>") or NFC tap ("nfc:<uid>").
    func handleScan(_ payload: String) async {
        guard keyHashes.contains(hash(payload)) else {
            message = "That's not your code."
            return
        }
        guard needsScan else { return }
        silenceRinging()
        cancelBackups()
        do {
            try await scheduleBackups(for: nextOccurrence())
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}
