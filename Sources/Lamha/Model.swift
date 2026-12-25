import SwiftUI

enum HUD: Equatable {
    case volume(Float, muted: Bool)
    case brightness(Float)
    case power(Int, charging: Bool)
    case lowBattery(Int)
    case device(String, battery: String?)
    case study(StudyTimer.Phase)
    case studyDone
    case unlocked
    case mode(String, icon: String, on: Bool)
    case track(String, forward: Bool)

    /// Two HUDs of the same kind replace each other without a transition.
    var kind: String {
        switch self {
        case .volume: return "volume"
        case .brightness: return "brightness"
        case .power: return "power"
        case .lowBattery: return "low"
        case .device: return "device"
        case .study, .studyDone: return "study"
        case .unlocked: return "unlocked"
        case .mode: return "mode"
        case .track: return "track"
        }
    }
}

enum Prefs {
    static let defaults: [String: Any] = [
        "openOnHover": false, "showMedia": true, "showSystemMedia": true, "showHUD": true,
        "showBattery": true, "showDevice": true, "showUnlock": true,
        "replaceSystemHUD": false, "haptics": true, "showModes": true, "showLyrics": true,
        "showIcon": true, "showWaves": true,
        "language": Lang.system, "enabled": true, "swipeTracks": true, "studySound": true, "lyricsShift": 0.0,
        "tabMirror": true, "tabClips": true, "tabShelf": true, "tabStudy": true, "tabMac": true,
    ]
    /// The main switch. While it is off every feature reads as off, whatever its own setting says.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "enabled") }
    static func on(_ key: String) -> Bool { enabled && UserDefaults.standard.bool(forKey: key) }
}

@MainActor final class NotchModel: ObservableObject {
    static let shared = NotchModel()

    @Published var expanded = false { didSet { MirrorService.shared.setActive(mirrorOpen) } }
    @Published var page = Page.home { didSet { MirrorService.shared.setActive(mirrorOpen) } }
    /// The mirror stays open while the pointer is elsewhere: a click outside or a swipe up closes it.
    var mirrorOpen: Bool { expanded && page == .mirror }
    @Published var hovering = false
    @Published var hud: HUD?
    @Published var notch = CGSize(width: 185, height: 33)
    @Published var battery = 100
    @Published var charging = false
    /// Sideways stretch of the closed notch while swiping. Negative is left.
    @Published var swipe: CGFloat = 0
    static let maxSwipe: CGFloat = 28

    static let canvas = CGSize(width: 680, height: 320)
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.78)

    private var hudToken = 0

    /// Trackpad taps. They are only felt while fingers rest on the trackpad.
    func tapHaptic(_ times: Int = 1) {
        guard Prefs.on("haptics") else { return }
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.07) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    /// Width of the closed notch's left and right sides. A side with nothing to show closes up.
    func wings(mediaActive: Bool) -> (left: CGFloat, right: CGFloat) {
        if StudyTimer.shared.active { return (88, 88) }
        guard mediaActive else { return (0, 0) }
        if lyricHeight > 0 { return (46, 46) }      // the lyric line needs the full width
        return (Prefs.on("showIcon") ? 46 : 0, Prefs.on("showWaves") ? 46 : 0)
    }
    /// How far the body sits from the centre of the screen when its sides differ.
    func bodyShift(mediaActive: Bool) -> CGFloat {
        guard !expanded, hud == nil else { return 0 }
        let w = wings(mediaActive: mediaActive)
        return (w.right - w.left) / 2
    }

    /// Size of the black body for the current state.
    func bodySize(mediaActive: Bool) -> CGSize {
        if expanded { return CGSize(width: 580, height: notch.height + (page == .mirror ? MirrorCard.picture.height + 20 : 172)) }
        var s = notch
        if hud != nil { s.width += 210 }
        else { let w = wings(mediaActive: mediaActive); s.width += w.left + w.right }
        if hovering { s.width += 10; s.height += 4 }
        return s
    }
    /// Room for the lyric line below the closed notch. It only shows text: clicks there reach the app underneath.
    var lyricHeight: CGFloat { expanded ? 0 : LyricsService.shared.height }

    func show(_ new: HUD, for seconds: Double = 1.6) {
        guard Prefs.enabled else { return }
        hudToken += 1
        let token = hudToken
        withAnimation(Self.spring) { hud = new }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.hudToken == token else { return }
            withAnimation(Self.spring) { self.hud = nil }
        }
    }

    /// Called after a setting changes.
    func prefsChanged() {
        if !Page.visible.contains(page) { page = .home }
        objectWillChange.send()
    }

    func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        withAnimation(Self.spring) { expanded = value }
        if !value {      // opening the notch later must not turn the camera on by itself
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                if let self, !self.expanded, self.page == .mirror { self.page = .home }
            }
        }
        if value { tapHaptic(); ShelfService.shared.prune() }
        StatsService.shared.setActive(value)
        if value { MediaService.shared.refresh(); CalendarService.shared.reload(); ModeService.shared.refreshAirplane() }
    }
}
