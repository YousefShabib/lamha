import AppKit
import SwiftUI

/// A soft light around the edge of the screen, for the face in front of it. Clicks pass straight through.
@MainActor final class EdgeLight: ObservableObject {
    static let shared = EdgeLight()
    enum Tint: String, CaseIterable {
        case white, gold, amber, peach, pink, red, purple, indigo, blue, cyan, mint, green
        var name: String {
            switch self {
            case .white: return L("أبيض", "White")
            case .gold: return L("ذهبي", "Gold")
            case .amber: return L("برتقالي", "Amber")
            case .peach: return L("خوخي", "Peach")
            case .pink: return L("زهري", "Pink")
            case .red: return L("أحمر", "Red")
            case .purple: return L("بنفسجي", "Purple")
            case .indigo: return L("نيلي", "Indigo")
            case .blue: return L("أزرق", "Blue")
            case .cyan: return L("سماوي", "Cyan")
            case .mint: return L("نعناعي", "Mint")
            case .green: return L("أخضر", "Green")
            }
        }
        var rgb: (Double, Double, Double) {
            switch self {
            case .white: return (1, 1, 1)
            case .gold: return (1, 0.78, 0.22)
            case .amber: return (1, 0.55, 0.10)
            case .peach: return (1, 0.62, 0.48)
            case .pink: return (1, 0.36, 0.66)
            case .red: return (1, 0.18, 0.18)
            case .purple: return (0.66, 0.30, 1)
            case .indigo: return (0.36, 0.30, 1)
            case .blue: return (0.12, 0.45, 1)
            case .cyan: return (0.10, 0.84, 1)
            case .mint: return (0.25, 0.95, 0.72)
            case .green: return (0.22, 0.90, 0.30)
            }
        }
        /// `tone` runs from pale to full colour. White runs from cool to warm instead, with pure white in the middle.
        func color(_ tone: Double) -> Color {
            func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
                Color(.sRGB, red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
            }
            if self == .white { return tone < 0.5 ? mix((0.72, 0.86, 1), (1, 1, 1), tone * 2) : mix((1, 1, 1), (1, 0.80, 0.56), tone * 2 - 1) }
            return mix((1, 1, 1), rgb, 0.15 + 0.85 * tone)
        }
    }

    @Published private(set) var on = false          // never restored: the app always starts with the light off
    @Published var tint = Tint(rawValue: UserDefaults.standard.string(forKey: "lightTint") ?? "") ?? .white { didSet { UserDefaults.standard.set(tint.rawValue, forKey: "lightTint") } }
    @Published var tone = EdgeLight.stored("lightTone", 0.5) { didSet { UserDefaults.standard.set(tone, forKey: "lightTone") } }
    @Published var strength = EdgeLight.stored("lightStrength", 0.9) { didSet { UserDefaults.standard.set(strength, forKey: "lightStrength") } }
    @Published var width = EdgeLight.stored("lightWidth", 0.4) { didSet { UserDefaults.standard.set(width, forKey: "lightWidth") } }
    var color: Color { tint.color(tone) }
    var points: CGFloat { 12 + 168 * width }
    private var window: NSPanel?

    private static func stored(_ k: String, _ d: Double) -> Double { UserDefaults.standard.object(forKey: k) == nil ? d : min(max(UserDefaults.standard.double(forKey: k), 0), 1) }

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { EdgeLight.shared.place() }
        }
    }
    func toggle() { set(!on) }
    func set(_ new: Bool) {
        guard new != on else { return }
        withAnimation(.easeInOut(duration: 0.3)) { on = new }
        if new {
            if window == nil {
                let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
                p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)     // over the menu bar, under the notch
                p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
                p.ignoresMouseEvents = true
                p.hidesOnDeactivate = false
                let h = NSHostingView(rootView: LightRing()); h.sizingOptions = []
                p.contentView = h
                window = p
            }
            place()
            window?.orderFrontRegardless()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in if self?.on == false { self?.window?.orderOut(nil) } }
        }
    }
    private func place() { if let s = NSScreen.withNotch { window?.setFrame(s.frame, display: true) } }
}

private struct LightRing: View {
    @ObservedObject var light = EdgeLight.shared
    var body: some View {
        let w = light.points
        ZStack {
            // A bright solid edge that melts into the screen.
            RoundedRectangle(cornerRadius: 12 + w * 0.5, style: .continuous).inset(by: -w * 0.4).strokeBorder(light.color, lineWidth: w * 1.25).blur(radius: w * 0.16)
            RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: -8).strokeBorder(light.color, lineWidth: w * 0.45 + 8)
        }
        .compositingGroup().opacity(light.on ? light.strength : 0).ignoresSafeArea()
    }
}

/// The light's settings in the mirror tab.
struct LightControls: View {
    @ObservedObject var light = EdgeLight.shared
    var body: some View {
        VStack(alignment: Lang.edge, spacing: 6) {
            Button { light.toggle(); NotchModel.shared.tapHaptic() } label: {
                Label(light.on ? L("طفّي الإضاءة", "Turn light off") : L("شغّل الإضاءة", "Turn light on"), systemImage: "power").font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(light.on ? .black : .white).frame(maxWidth: .infinity).frame(height: 26)
                    .background(light.on ? AnyShapeStyle(light.color) : AnyShapeStyle(.white.opacity(0.12)), in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 6), spacing: 3) {
                ForEach(EdgeLight.Tint.allCases, id: \.self) { t in
                    Button { light.tint = t; light.set(true) } label: {
                        Circle().fill(t.color(t == .white ? 0.5 : 0.85)).frame(width: 16, height: 16)
                            .padding(2).overlay { Circle().stroke(.white, lineWidth: light.tint == t ? 1.5 : 0) }.contentShape(Circle())
                    }.buttonStyle(.plain).help(t.name).accessibilityLabel(t.name).accessibilityAddTraits(light.tint == t ? .isSelected : [])
                }
            }
            LightSlider(name: L("درجة اللون", "Tone"), value: $light.tone, track: [light.tint.color(0), light.tint.color(0.5), light.tint.color(1)])
            LightSlider(name: L("القوة", "Strength"), value: Binding(get: { (light.strength - 0.1) / 0.9 }, set: { light.strength = 0.1 + 0.9 * $0 }), track: [light.color.opacity(0.12), light.color])
            LightSlider(name: L("السمك", "Thickness"), value: $light.width, track: [.white.opacity(0.15), .white.opacity(0.4)])
        }
    }
}

private struct LightSlider: View {
    let name: String
    @Binding var value: Double
    let track: [Color]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(name); Spacer(); Text("\(Int((value * 100).rounded()))%").monospacedDigit() }
                .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.65)).environment(\.layoutDirection, Lang.direction)
            GeometryReader { g in
                let span = g.size.width - 14
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)).frame(height: 7)
                    Circle().fill(.white).shadow(color: .black.opacity(0.5), radius: 2).frame(width: 14, height: 14).offset(x: span * value)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value = min(max(($0.location.x - 7) / span, 0), 1) })
            }.frame(height: 14)
        }
        .accessibilityElement().accessibilityLabel(name).accessibilityValue("\(Int(value * 100))%")
        .accessibilityAdjustableAction { value = min(max(value + ($0 == .increment ? 0.1 : -0.1), 0), 1) }
    }
}
