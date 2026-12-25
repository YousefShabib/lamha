import AppKit
import CoreWLAN
import SwiftUI

/// Device modes: Focus (Do Not Disturb, Personal, ...) and a Mac stand-in for airplane mode.
@MainActor final class ModeService: ObservableObject {
    static let shared = ModeService()
    static let dnd = "com.apple.donotdisturb.mode.default", personal = "com.apple.focus.personal-time"

    @Published var focus: String?          // identifier of the active Focus, "" when on but unknown
    @Published var airplane = false
    @Published var canReadNames = false

    private let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")
    private var watcher: DispatchSourceFileSystemObject?
    private var requested: (id: String, date: Date)?
    private var ready = false

    func start() {
        // macOS posts these without telling which Focus it is.
        for (name, on) in [("_NSDoNotDisturbEnabledNotification", true), ("_NSDoNotDisturbDisabledNotification", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ModeService.shared.focusPosted(on) }
            }
        }
        readFile()
        ready = true
        watch()
        refreshAirplane()
    }

    // MARK: Focus
    private func focusPosted(_ on: Bool) {
        if canReadNames { return readFile() }
        if on, let r = requested, Date().timeIntervalSince(r.date) < 6 { set(r.id) } else { set(on ? "" : nil) }
    }

    private func set(_ new: String?) {
        guard new != focus else { return }
        let old = focus
        focus = new
        guard ready, Prefs.on("showModes") else { return }
        NotchModel.shared.show(.mode(Self.name(new ?? old ?? ""), icon: Self.icon(new ?? old ?? ""), on: new != nil), for: 2.2)
    }

    /// Needs Full Disk Access. Trying also makes Lamha appear in that list in System Settings.
    private func readFile() {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("Assertions.json")),
              let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { canReadNames = false; return }
        canReadNames = true
        let ids = (root["data"] as? [[String: Any]] ?? [])
            .flatMap { $0["storeAssertionRecords"] as? [[String: Any]] ?? [] }
            .compactMap { ($0["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String }
        set(ids.last)
    }

    private func watch() {
        guard canReadNames else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { ModeService.shared.readFile() } }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        watcher = s
    }

    static func name(_ id: String) -> String {
        switch id {
        case dnd: return L("عدم الإزعاج", "Do Not Disturb")
        case personal: return L("وقت شخصي", "Personal")
        case "com.apple.focus.work": return L("العمل", "Work")
        case "com.apple.sleep.sleep-mode": return L("النوم", "Sleep")
        case "airplane": return L("وضع الطيران", "Airplane Mode")
        default: return L("التركيز", "Focus")
        }
    }
    static func icon(_ id: String) -> String {
        switch id {
        case personal: return "person.fill"
        case "com.apple.focus.work": return "briefcase.fill"
        case "com.apple.sleep.sleep-mode": return "bed.double.fill"
        case "airplane": return "airplane"
        default: return "moon.fill"
        }
    }

    /// macOS only lets Shortcuts switch a Focus, so each button runs a small shortcut.
    func toggleFocus(_ id: String) {
        requested = (id, Date())
        let name = id == Self.personal ? "Lamha Personal" : "Lamha DND"
        DispatchQueue.global(qos: .userInitiated).async {
            func shortcuts(_ args: [String]) -> (Int32, String) {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                p.arguments = args; p.standardInput = FileHandle.nullDevice   // it would wait for piped input
                p.standardOutput = out; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return (1, "") }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                return (p.terminationStatus, text)
            }
            if shortcuts(["list"]).1.components(separatedBy: "\n").contains(name) { _ = shortcuts(["run", name]) }
            else if let f = Bundle.main.url(forResource: name, withExtension: "shortcut") {
                DispatchQueue.main.async { NSWorkspace.shared.open(f) }     // first use: offer to add it
            }
        }
    }

    // MARK: Airplane: Macs have no such mode, so this is Wi-Fi and Bluetooth off together.
    private typealias GetPower = @convention(c) () -> Int32
    private typealias SetPower = @convention(c) (Int32) -> Void
    private static let bt = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)
    private static let btGet = dlsym(bt, "IOBluetoothPreferenceGetControllerPowerState").map { unsafeBitCast($0, to: GetPower.self) }
    private static let btSet = dlsym(bt, "IOBluetoothPreferenceSetControllerPowerState").map { unsafeBitCast($0, to: SetPower.self) }

    private var wifiOn: Bool { CWWiFiClient.shared().interface()?.powerOn() ?? false }
    private var bluetoothOn: Bool { (Self.btGet?() ?? 0) != 0 }

    func refreshAirplane() {
        let now = !wifiOn && !bluetoothOn
        if airplane != now { airplane = now }
    }

    func toggleAirplane() {
        let on = !airplane, d = UserDefaults.standard
        if on {
            // Remember what was on, so leaving the mode restores exactly that.
            d.set(wifiOn, forKey: "airplaneWifi"); d.set(bluetoothOn, forKey: "airplaneBluetooth")
            try? CWWiFiClient.shared().interface()?.setPower(false)
            Self.btSet?(0)
        } else {
            let wifi = d.object(forKey: "airplaneWifi") as? Bool ?? true, blue = d.object(forKey: "airplaneBluetooth") as? Bool ?? true
            if wifi || !blue { try? CWWiFiClient.shared().interface()?.setPower(true) }
            if blue { Self.btSet?(1) }
        }
        airplane = on
        if Prefs.on("showModes") { NotchModel.shared.show(.mode(Self.name("airplane"), icon: "airplane", on: on), for: 2.2) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { ModeService.shared.refreshAirplane() } }
    }
}

struct ModeButtons: View {
    @ObservedObject var modes = ModeService.shared
    var body: some View {
        HStack(spacing: 8) {
            button("airplane", modes.airplane) { modes.toggleAirplane() }
            button(ModeService.dnd, modes.focus == ModeService.dnd || modes.focus == "") { modes.toggleFocus(ModeService.dnd) }
            button(ModeService.personal, modes.focus == ModeService.personal) { modes.toggleFocus(ModeService.personal) }
        }
    }
    private func button(_ id: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: ModeService.icon(id)).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? .black : .white)
                .frame(maxWidth: .infinity).frame(height: 25)
                .background(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.1)), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).help(ModeService.name(id)).accessibilityLabel(ModeService.name(id))
    }
}
