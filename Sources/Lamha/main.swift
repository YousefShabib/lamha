import AppKit
import ServiceManagement
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var shared: AppDelegate { NSApp.delegate as! AppDelegate }
    private var notch: NotchWindowController?
    private var status: NSStatusItem?
    private var control: NSWindow?
    private let power = NSMenuItem(), panel = NSMenuItem(), quit = NSMenuItem()
    private var firstSection = ControlView.Section.home
    private var started = false

    func applicationDidFinishLaunching(_ n: Notification) {
        // Installs from before there was an English version stay in Arabic.
        let wasArabic = UserDefaults.standard.bool(forKey: "launchedBefore") && UserDefaults.standard.object(forKey: "language") == nil
        UserDefaults.standard.register(defaults: Prefs.defaults)
        // LAMHA_DEMO=live|expanded|volume|power|control:music shows a fixed state for checking the design.
        if let demo = ProcessInfo.processInfo.environment["LAMHA_DEMO"] { return showDemo(demo) }
        if wasArabic { UserDefaults.standard.set("ar", forKey: "language") }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        power.action = #selector(togglePower); power.target = self
        menu.addItem(power)
        menu.addItem(.separator())
        panel.action = #selector(openControl); panel.target = self; panel.keyEquivalent = ","
        quit.action = #selector(NSApplication.terminate(_:)); quit.keyEquivalent = "q"
        menu.addItem(panel)
        menu.addItem(quit)
        item.menu = menu
        status = item

        apply(Prefs.enabled)
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            try? SMAppService.mainApp.register()
        }
        // Starting with the Mac is tied to where the app sits, so renew it after a move.
        let path = Bundle.main.bundlePath, d = UserDefaults.standard
        if path.hasPrefix("/Applications/"), d.string(forKey: "installedAt") != path {
            d.set(path, forKey: "installedAt")
            if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister(); try? SMAppService.mainApp.register() }
        }
        // Opened by hand: show the window. Started with the Mac: stay out of the way.
        if !startedQuietly { openControl() }
    }

    private var startedQuietly: Bool {
        if CommandLine.arguments.contains("--background") { return true }
        let e = NSAppleEventManager.shared().currentAppleEvent
        if e?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem { return true }
        return Date().timeIntervalSince(MacFacts.read().boot) < 180
    }

    // MARK: Main switch
    @objc private func togglePower() { setEnabled(!Prefs.enabled) }
    func setEnabled(_ on: Bool) {
        guard on != Prefs.enabled else { return }
        UserDefaults.standard.set(on, forKey: "enabled")
        apply(on)
    }

    /// Off leaves nothing behind: no notch window, no key listener, no helper process, no clipboard history.
    private func apply(_ on: Bool) {
        if on {
            if notch == nil { notch = NotchWindowController() }
            if started { MediaService.shared.resume() } else { startOnce() }
            KeyTap.shared.start()
            ClipboardService.shared.start()
            LyricsService.shared.update()
        } else {
            KeyTap.shared.stop()
            ClipboardService.shared.stop()
            StudyTimer.shared.pause()
            MediaService.shared.stop()
            LyricsService.shared.update()
            notch?.stop(); notch = nil
            EdgeLight.shared.set(false)
            PhotoWindow.shared.close()
        }
        nameMenu()
    }

    /// Also called after the language changes.
    func nameMenu() {
        let on = Prefs.enabled
        panel.title = L("لوحة التحكم…", "Control Panel…")
        quit.title = L("إنهاء Lamha", "Quit Lamha")
        power.title = on ? L("أطفئ Lamha", "Turn Lamha Off") : L("شغّل Lamha", "Turn Lamha On")
        status?.button?.image = NSImage(systemSymbolName: on ? "rectangle.topthird.inset.filled" : "rectangle", accessibilityDescription: on ? L("Lamha شغّال", "Lamha is on") : L("Lamha مطفي", "Lamha is off"))
        status?.button?.appearsDisabled = !on
    }

    /// Listeners that only react to system events. They stay quiet while the main switch is off.
    private func startOnce() {
        started = true
        MediaService.shared.start()
        AudioService.shared.start()
        BatteryService.shared.start()
        CalendarService.shared.start()
        ModeService.shared.start()
        ShelfService.shared.start()
        LyricsService.shared.start()
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if Prefs.on("showUnlock") { NotchModel.shared.show(.unlocked, for: 2) } }
        }
    }

    // MARK: Control window
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openControl(); return false }
    func applicationWillTerminate(_ n: Notification) { SystemMedia.shared.stop() }

    @objc func openControl() {
        if control == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ControlView(start: firstSection)))
            w.title = "Lamha"
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]   // open where the user is
            w.delegate = self
            w.setContentSize(NSSize(width: 700, height: 500))
            w.center()
            control = w
        }
        NSApp.setActivationPolicy(.regular)     // a Dock icon while the window is open
        NSApp.activate(ignoringOtherApps: true)
        control?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.deactivate()          // hand the keyboard back to the app behind
    }

    private func showDemo(_ name: String) {
        if name == "login" { print("login item:", SMAppService.mainApp.status.rawValue); fflush(stdout); return NSApp.terminate(nil) }
        notch = NotchWindowController()
        notch?.pinned = true
        let m = NotchModel.shared
        MediaService.shared.loadDemo()
        CalendarService.shared.loadDemo()
        if name.hasPrefix("control") {
            firstSection = ControlView.Section.allCases.first { name.hasSuffix(":\($0)") } ?? .home
            return openControl()
        }
        switch name {
        case "expanded": m.setExpanded(true)
        case "paused": MediaService.shared.playing = false
        case "studylive": StudyTimer.shared.toggle()
        case "studyrun": m.page = .study; m.setExpanded(true); StudyTimer.shared.toggle()
        case "shelf": m.page = .shelf; m.setExpanded(true); ShelfService.shared.start()
        case "study": m.page = .study; m.setExpanded(true)
        case "clips": m.page = .clips; m.setExpanded(true); ClipboardService.shared.check()
        case "clipaccess":
            if #available(macOS 15.4, *) { print("access behaviour:", NSPasteboard.general.accessBehavior.rawValue) }
            print("can read:", NSPasteboard.general.pasteboardItems != nil); fflush(stdout)
        case "mac": m.page = .mac; BatteryService.shared.start(); m.setExpanded(true)
        case "lyrics": LyricsService.shared.loadDemo(from: 81)
        case "lyricscheck": LyricsService.shared.check([("Blinding Lights", "The Weeknd", 200), ("Tamally Maak", "Amr Diab", 269), ("Here Comes The Sun - Remastered 2009", "The Beatles", 185), ("Zzqx Not A Song", "Nobody Qqz", 100)])
        case "mirror", "mirrorphoto", "mirrorsave":
            MirrorService.shared.loadDemo(photos: 5)
            m.page = .mirror; m.setExpanded(true)
            if name == "mirrorphoto" { PhotoWindow.shared.open(MirrorService.shared.photos[2].id) }
            if name == "mirrorsave" { MirrorService.shared.checkSaving(FileManager.default.temporaryDirectory.appendingPathComponent("lamha-check")) }
        case "light": MirrorService.shared.loadDemo(photos: 5); m.page = .mirror; m.setExpanded(true); EdgeLight.shared.set(true)
        case "mirrorcheck": MirrorService.shared.check()
        case "volume": m.show(.volume(0.56, muted: false), for: 60)
        case "brightness": m.show(.brightness(0.75), for: 60)
        case "device": m.show(.device("AirPods Pro", battery: "L 92  R 88"), for: 60)
        case "mode": m.show(.mode(ModeService.name(ModeService.personal), icon: "person.fill", on: true), for: 60)
        case "power": m.show(.power(84, charging: true), for: 60)
        case "cycle": Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { _ in MainActor.assumeIsolated { m.setExpanded(!m.expanded) } }
        default: break
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
