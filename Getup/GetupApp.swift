import SwiftUI

@main
struct GetupApp: App {
    @State private var controller = AlarmController()

    var body: some Scene {
        WindowGroup {
            ContentView(c: controller)
        }
    }
}
