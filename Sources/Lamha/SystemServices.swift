import AppKit
import AudioToolbox
import CoreAudio
import EventKit
import IOKit.ps

// MARK: Volume and output device
@MainActor final class AudioService {
    static let shared = AudioService()
    private var device = AudioDeviceID(0)
    private var attached = Set<AudioDeviceID>()
    private var quietUntil = Date()

    private static func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private var volAddr = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private var muteAddr = addr(kAudioDevicePropertyMute)
    private var defAddr = addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)

    func start() {
        attach()
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let old = self.device
                self.attach()
                if self.device != old, Prefs.on("showDevice") { self.announceDevice() }
            }
        }
    }

    private func announceDevice() {
        let name = self.name(), id = device
        NotchModel.shared.show(.device(name, battery: nil), for: 3)
        // Battery levels arrive a moment after the headphones connect.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            StatsService.shared.readHeadphones { [weak self] in
                guard let self, self.device == id, let b = StatsService.shared.headphoneText,
                      NotchModel.shared.hud?.kind == "device" else { return }
                NotchModel.shared.show(.device(name, battery: b), for: 3)
            }
        }
    }

    private func attach() {
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defAddr, 0, nil, &size, &device)
        quietUntil = Date().addingTimeInterval(1)   // a new device reports its volume once
        let id = device
        guard attached.insert(id).inserted else { return }
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.device == id, Date() > self.quietUntil else { return }
                self.announce()
            }
        }
        AudioObjectAddPropertyListenerBlock(id, &volAddr, .main, changed)
        AudioObjectAddPropertyListenerBlock(id, &muteAddr, .main, changed)
    }

    func announce() {
        if Prefs.on("showHUD") { NotchModel.shared.show(.volume(volume, muted: muted || volume < 0.001)) }
    }

    private func name() -> String {
        var a = Self.addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        AudioObjectGetPropertyData(device, &a, 0, nil, &size, &s)
        return (s?.takeRetainedValue() as String?) ?? "—"
    }

    var canSet: Bool {
        var ok = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(device, &volAddr, &ok) == noErr && ok.boolValue
    }
    var volume: Float {
        get {
            var v: Float32 = 0, size = UInt32(4)
            AudioObjectGetPropertyData(device, &volAddr, 0, nil, &size, &v)
            return v
        }
        set {
            var v = min(max(newValue, 0), 1)
            AudioObjectSetPropertyData(device, &volAddr, 0, nil, 4, &v)
        }
    }
    var muted: Bool {
        get {
            var v: UInt32 = 0, size = UInt32(4)
            AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &size, &v)
            return v == 1
        }
        set { var v: UInt32 = newValue ? 1 : 0; AudioObjectSetPropertyData(device, &muteAddr, 0, nil, 4, &v) }
    }
}

// MARK: Built-in display brightness (private framework, loaded at run time)
enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getter = dlsym(lib, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let setter = dlsym(lib, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }

    private static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), n: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    static var value: Float? {
        guard let display, let getter else { return nil }
        var v: Float = 0
        return getter(display, &v) == 0 ? v : nil
    }
    static func set(_ v: Float) -> Bool {
        guard let display, let setter else { return false }
        return setter(display, min(max(v, 0), 1)) == 0
    }
}

// MARK: Media keys. Needs Accessibility; swallowing the key stops the system overlay.
@MainActor final class KeyTap: ObservableObject {
    static let shared = KeyTap()
    @Published var active = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?

    func start() {
        sync()
        if Prefs.on("replaceSystemHUD"), !AXIsProcessTrusted() { requestAccess() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { KeyTap.shared.sync() } }
    }
    /// The keys go straight to macOS again, with Apple's own overlay.
    func stop() { timer?.invalidate(); timer = nil; remove() }

    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func sync() {
        let want = Prefs.on("replaceSystemHUD") && AXIsProcessTrusted()
        if want, tap == nil { install() } else if !want, tap != nil { remove() }
    }

    private func install() {
        let callback: CGEventTapCallBack = { _, type, event, _ in
            let swallow = MainActor.assumeIsolated { KeyTap.shared.handle(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(1 << 14), callback: callback, userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        active = true
    }

    private func remove() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; active = false
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == 14, let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8 else { return false }
        let key = (e.data1 & 0xFFFF0000) >> 16
        let down = (e.data1 & 0xFF00) >> 8 == 0xA
        let mods = e.modifierFlags.intersection([.option, .shift, .command, .control])
        if mods == .option { return false }                       // Option+key opens System Settings
        let step: Float = mods == [.option, .shift] ? 1 / 64 : 1 / 16
        let audio = AudioService.shared
        switch key {
        case 0, 1:
            guard audio.canSet else { return false }
            if down {
                if audio.muted { audio.muted = false }
                audio.volume += key == 0 ? step : -step
                audio.announce()
            }
            return true
        case 7:
            guard audio.canSet else { return false }
            if down { audio.muted.toggle(); audio.announce() }
            return true
        case 2, 3:
            guard let now = Brightness.value else { return false }
            if down {
                let v = min(max(now + (key == 2 ? step : -step), 0), 1)
                guard Brightness.set(v) else { return false }
                if Prefs.on("showHUD") { NotchModel.shared.show(.brightness(v)) }
            }
            return true
        default: return false
        }
    }
}

// MARK: Battery
@MainActor final class BatteryService {
    static let shared = BatteryService()
    private var ready = false

    func start() {
        read()
        let src = IOPSNotificationCreateRunLoopSource({ _ in MainActor.assumeIsolated { BatteryService.shared.read() } }, nil)
        if let s = src?.takeRetainedValue() { CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes) }
    }

    private func read() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let m = NotchModel.shared, before = (m.battery, m.charging)
            if before.0 != level { m.battery = level }
            if before.1 != plugged { m.charging = plugged }
            if ready, Prefs.on("showBattery") {
                if before.1 != plugged { m.show(.power(level, charging: plugged), for: 2.4) }
                else if !plugged, [20, 10, 5].contains(where: { before.0 > $0 && level <= $0 }) { m.show(.lowBattery(level), for: 4) }
            }
            ready = true
        }
    }
}

// MARK: Calendar
@MainActor final class CalendarService: ObservableObject {
    static let shared = CalendarService()
    struct Item: Identifiable { let id: String, title: String, start: Date, allDay: Bool, color: NSColor }
    @Published var items: [Item] = []
    @Published var granted = false
    private let store = EKEventStore()
    private var fixed = false          // demo events

    func start() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { CalendarService.shared.reload() }
        }
        reload()
    }

    func request() {
        if EKEventStore.authorizationStatus(for: .event) == .denied {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        store.requestFullAccessToEvents { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { CalendarService.shared.reload() } } }
    }

    /// Made-up events, so a demo never shows the real calendar.
    func loadDemo() {
        fixed = true; granted = true
        let hour = Calendar.current.dateInterval(of: .hour, for: Date())!.end
        items = [Item(id: "1", title: L("محاضرة التصميم", "Design lecture"), start: hour, allDay: false, color: .systemOrange),
                 Item(id: "2", title: L("قهوة مع الفريق", "Coffee with the team"), start: hour.addingTimeInterval(7200), allDay: false, color: .systemTeal)]
    }

    func reload() {
        guard !fixed else { return }
        granted = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard granted else { return }
        let now = Date(), cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now))!
        var seen = Set<String>()
        items = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .filter { seen.insert("\($0.title ?? "")|\($0.startDate.timeIntervalSince1970)").inserted }   // same event in two calendars
            .prefix(2)
            .map { Item(id: "\($0.eventIdentifier ?? "")\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "—",
                        start: $0.startDate, allDay: $0.isAllDay, color: $0.calendar.color) }
    }
}
