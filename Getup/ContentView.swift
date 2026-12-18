import SwiftUI

struct ContentView: View {
    var c: AlarmController
    @Environment(\.scenePhase) private var phase
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if c.needsScan {
                ScanView(c: c)
            } else {
                HomeView(c: c)
            }
        }
        .onReceive(tick) { c.now = $0 }
        .onAppear { c.resume() }
        .onChange(of: phase) { _, new in
            if new == .active { c.now = Date() }
        }
    }
}

// MARK: - Alarm is due: scan to dismiss

struct ScanView: View {
    var c: AlarmController
    @State private var showQR = false
    @State private var nfc = NFCReader()

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "alarm.waves.left.and.right.fill")
                .font(.system(size: 72))
                .foregroundStyle(.orange)
            Text("Get up and scan your code")
                .font(.title.bold())
                .multilineTextAlignment(.center)
            Text("Backup alarms keep ringing until you do.")
                .foregroundStyle(.secondary)
            if let m = c.message { Text(m).foregroundStyle(.red) }
            Spacer()
            Button { showQR = true } label: {
                Label("Scan QR code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)

            if NFCReader.isAvailable {
                Button {
                    nfc.begin(prompt: "Hold your iPhone near your tag") { p in
                        Task { await c.handleScan(p) }
                    }
                } label: {
                    Label("Tap NFC tag", systemImage: "wave.3.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
            }
        }
        .padding()
        .sheet(isPresented: $showQR) {
            QRScannerView { p in
                showQR = false
                Task { await c.handleScan(p) }
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - Setup

struct HomeView: View {
    @Bindable var c: AlarmController
    @State private var showQR = false
    @State private var nfc = NFCReader()

    private var timeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: c.hour, minute: c.minute, second: 0, of: Date()) ?? Date() },
            set: {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: $0)
                c.hour = comps.hour ?? 7
                c.minute = comps.minute ?? 0
            }
        )
    }

    private let dayLabels = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Wake up") {
                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    HStack {
                        ForEach(1...7, id: \.self) { wd in
                            let on = c.weekdays.contains(wd)
                            Text(dayLabels[wd - 1])
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(on ? Color.orange : Color.gray.opacity(0.2), in: Circle())
                                .foregroundStyle(on ? .white : .primary)
                                .onTapGesture {
                                    if on { c.weekdays.remove(wd) } else { c.weekdays.insert(wd) }
                                }
                        }
                    }
                }

                Section {
                    Button("Register a QR code") { showQR = true }
                    if NFCReader.isAvailable {
                        Button("Register an NFC tag") {
                            nfc.begin(prompt: "Hold your iPhone near the tag") { c.addKey($0) }
                        }
                    }
                    if !c.keyHashes.isEmpty {
                        Button("Remove all registered codes", role: .destructive) { c.clearKeys() }
                    }
                } header: {
                    Text("Your off switch (\(c.keyHashes.count) registered)")
                } footer: {
                    Text("Put it somewhere you can't reach from bed: bathroom, kitchen, garage.")
                }

                Section {
                    if c.isArmed {
                        if let p = c.pendingFire {
                            LabeledContent("Next alarm", value: p.formatted(date: .abbreviated, time: .shortened))
                        }
                        Button("Re-arm with these settings") { Task { await c.arm() } }
                        Button("Disarm", role: .destructive) { c.disarm() }
                    } else {
                        Button("Arm alarm") { Task { await c.arm() } }
                            .bold()
                    }
                    if let m = c.message { Text(m).foregroundStyle(.red) }
                } footer: {
                    Text("Before bed: arm it, plug in the phone, and leave Getup running in the background. Don't force-quit it. If iOS closes the app overnight, the normal alarms still go off.")
                }
            }
            .navigationTitle("Getup")
        }
        .sheet(isPresented: $showQR) {
            QRScannerView { p in
                showQR = false
                c.addKey(p)
            }
            .ignoresSafeArea()
        }
    }
}
