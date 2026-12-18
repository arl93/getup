import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// Required by AlarmKit's attributes generic parameter. Nothing custom needed.
struct GetupMetadata: AlarmMetadata {}

/// Tapped from the alarm's lock-screen "Scan" button: just opens the app,
/// where ContentView shows the scan screen because the alarm is due.
struct OpenScannerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Scan to turn off"
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Runs whenever someone presses Stop on a ringing alarm. If the wake-up hasn't been
/// verified by a scan yet, it schedules another alarm 15 seconds out, so Stop never wins.
struct StopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop"
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await ChainKeeper.extendIfNeeded()
        return .result()
    }
}

enum AlarmScheduling {
    static func submit(id: UUID, schedule: Alarm.Schedule) async throws {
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
            stopIntent: StopIntent(),
            secondaryIntent: OpenScannerIntent(),
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
    }
}

/// Works straight from UserDefaults so it can run from the Stop intent without the UI.
enum ChainKeeper {
    static let extraKey = "extras"

    static func extendIfNeeded() async {
        let d = UserDefaults.standard
        guard d.bool(forKey: "armed"),
              let due = d.object(forKey: "pendingFire") as? Date,
              Date() >= due else { return }
        let id = UUID()
        do {
            try await AlarmScheduling.submit(id: id, schedule: .fixed(Date().addingTimeInterval(15)))
            var ids = d.stringArray(forKey: extraKey) ?? []
            ids.append(id.uuidString)
            d.set(Array(ids.suffix(10)), forKey: extraKey)
        } catch {}
    }

    static func cancelAll() {
        let d = UserDefaults.standard
        for s in d.stringArray(forKey: extraKey) ?? [] {
            if let u = UUID(uuidString: s) { try? AlarmManager.shared.cancel(id: u) }
        }
        d.removeObject(forKey: extraKey)
    }
}
