import AlarmKit
import AppIntents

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
