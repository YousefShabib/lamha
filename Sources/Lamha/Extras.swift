import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: Sound waves
/// Bars that move while sound plays and rest while it is paused.
/// Core Animation runs them, so Lamha itself does no work per frame. Decorative: it does not listen to the audio.
struct WaveBars: NSViewRepresentable {
    var playing: Bool
    func makeNSView(context: Context) -> WaveBarsView { WaveBarsView() }
    func updateNSView(_ v: WaveBarsView, context: Context) { v.playing = playing }
    func sizeThatFits(_ p: ProposedViewSize, nsView: WaveBarsView, context: Context) -> CGSize? { WaveBarsView.size }
}

final class WaveBarsView: NSView {
    static let size = CGSize(width: 26, height: 16)
    // Rest height, peak and speed per bar: a hill shape with uneven timing so it never looks looped.
    private static let shape: [(rest: CGFloat, peak: CGFloat, time: Double)] =
        [(0.22, 0.55, 0.47), (0.36, 0.85, 0.36), (0.55, 1.0, 0.53), (0.42, 0.9, 0.41), (0.30, 0.7, 0.58), (0.20, 0.5, 0.44)]
    private var bars: [CALayer] = []
    var playing = false { didSet { if playing != oldValue { apply() } } }

    override init(frame: NSRect) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        for (i, s) in Self.shape.enumerated() {
            let b = CALayer(), t = CGFloat(i) / CGFloat(Self.shape.count - 1)
            b.backgroundColor = CGColor(red: 1 - 0.02 * t, green: 0.70 - 0.25 * t, blue: 0.42, alpha: 1)
            b.cornerRadius = 1.25
            b.bounds = CGRect(x: 0, y: 0, width: 2.5, height: Self.size.height * s.rest)
            b.position = CGPoint(x: 1.75 + CGFloat(i) * 4.5, y: Self.size.height / 2)
            layer?.addSublayer(b)
            bars.append(b)
        }
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { Self.size }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { apply() } }

    private func apply() {
        for (b, s) in zip(bars, Self.shape) {
            let now = b.presentation()?.bounds.height ?? b.bounds.height, h = Self.size.height
            b.removeAllAnimations()
            let a = CABasicAnimation(keyPath: "bounds.size.height")
            a.fromValue = now
            if playing {
                a.toValue = h * s.peak
                a.duration = s.time; a.autoreverses = true; a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.fromValue = h * s.rest * 0.7
            } else {
                a.toValue = h * s.rest
                a.duration = 0.25
            }
            b.add(a, forKey: "wave")
        }
    }
}

// MARK: File shelf
/// Files parked in the notch. Only references are kept: the originals never move and are never deleted.
@MainActor final class ShelfService: ObservableObject {
    static let shared = ShelfService()
    @Published private(set) var files: [URL] = []
    @Published var targeted = false

    func start() {
        files = (UserDefaults.standard.stringArray(forKey: "shelf") ?? []).map { URL(fileURLWithPath: $0) }
        prune()
    }
    func prune() { files.removeAll { !FileManager.default.fileExists(atPath: $0.path) } }
    func add(_ url: URL) {
        guard url.isFileURL, !files.contains(url) else { return }
        withAnimation(NotchModel.spring) { files.append(url) }
        save()
        NotchModel.shared.tapHaptic()
    }
    func remove(_ url: URL) { withAnimation(NotchModel.spring) { files.removeAll { $0 == url } }; save() }
    func clear() { withAnimation(NotchModel.spring) { files = [] }; save() }
    func airDrop() { NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files) }
    private func save() { UserDefaults.standard.set(files.map(\.path), forKey: "shelf") }

    func accept(_ providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        for p in usable {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { MainActor.assumeIsolated { ShelfService.shared.add(url) } } }
            }
        }
        return !usable.isEmpty
    }
}

struct ShelfCard: View {
    @ObservedObject var shelf = ShelfService.shared
    var body: some View {
        Group {
            if shelf.files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 22)).foregroundStyle(Look.accent)
                    Text(L("اسحب ملفاتك لهون", "Drop your files here")).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(shelf.files, id: \.self) { item($0) } }.padding(.vertical, 10).padding(.leading, 12)
                    }
                    VStack(spacing: 8) {
                        action("AirDrop", "dot.radiowaves.left.and.right") { shelf.airDrop() }
                        action(L("فضّي الرف", "Empty"), "xmark") { shelf.clear() }
                    }.padding(.trailing, 12)
                }
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Look.accent, lineWidth: shelf.targeted ? 2 : 0) }
    }
    private func item(_ url: URL) -> some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 52, height: 52)
            Text(url.lastPathComponent).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
        }
        .frame(width: 80, height: 92).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button { shelf.remove(url) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).padding(4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("شيل من الرف", "Remove from shelf"))
        }
        .onTapGesture { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(url.lastPathComponent)
    }
    private func action(_ name: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(name, systemImage: icon).font(.system(size: 11, weight: .semibold)).frame(width: 92, height: 28)
                .background(.white.opacity(0.1), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

// MARK: Processor, memory and headphone battery
@MainActor final class StatsService: ObservableObject {
    static let shared = StatsService()
    @Published var cpu = 0.0
    @Published var memory = 0.0
    @Published var history: [Double] = []
    @Published var net = (down: 0.0, up: 0.0)
    @Published var facts = MacFacts()
    static let historyLength = 30
    private var meter = NetMeter()
    @Published var headphones: (left: Int?, right: Int?, single: Int?)?
    private var last: (busy: Double, total: Double)?
    private var timer: Timer?
    private var asked = Date.distantPast

    /// Samples only while the panel is open.
    func setActive(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        history = []
        facts = MacFacts.read()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in MainActor.assumeIsolated { StatsService.shared.sample() } }
        if Date().timeIntervalSince(asked) > 60 { readHeadphones() }
    }

    private func sample() {
        var load = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        let ok = withUnsafeMutablePointer(to: &load) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) }
        }
        if ok == KERN_SUCCESS {
            let t = load.cpu_ticks, idle = Double(t.2), busy = Double(t.0) + Double(t.1) + Double(t.3), total = busy + idle
            if let l = last, total > l.total {
                cpu = min(max((busy - l.busy) / (total - l.total), 0), 1)
                history = (history + [cpu]).suffix(Self.historyLength)
            }
            last = (busy, total)
        }
        if let r = meter.rates() { net = r }
        var vm = vm_statistics64(), m = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        let ok2 = withUnsafeMutablePointer(to: &vm) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(m)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &m) }
        }
        if ok2 == KERN_SUCCESS {
            // App memory + wired + compressed, as Activity Monitor counts it.
            let pages = Double(vm.internal_page_count) - Double(vm.purgeable_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
            memory = min(pages * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory), 1)
        }
    }

    func readHeadphones(_ done: (@MainActor () -> Void)? = nil) {
        asked = Date()
        DispatchQueue.global(qos: .utility).async {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let root = (try? JSONSerialization.jsonObject(with: out.fileHandleForReading.readDataToEndOfFile())) as? [String: Any]
            let connected = (root?["SPBluetoothDataType"] as? [[String: Any]] ?? [])
                .flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { $0.values }.compactMap { $0 as? [String: Any] }
            func level(_ d: [String: Any], _ k: String) -> Int? { (d["device_batteryLevel" + k] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            let found = connected.filter { ["Headset", "Headphones"].contains($0["device_minorType"] as? String ?? "") }
                .map { (left: level($0, "Left"), right: level($0, "Right"), single: level($0, "Main")) }
                .first { $0.left != nil || $0.right != nil || $0.single != nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { StatsService.shared.headphones = found; done?() } }
        }
    }
    var headphoneText: String? {
        guard let h = headphones else { return nil }
        if let l = h.left, let r = h.right { return "L \(l)  R \(r)" }
        return (h.single ?? h.left ?? h.right).map { "\($0)%" }
    }
}

// MARK: Row beside the notch: pages on the left, readings on the right
enum Page: CaseIterable {
    case home, mirror, clips, shelf, study, mac
    /// The home page is always there; the others can be hidden in the control window.
    var key: String? {
        switch self {
        case .home: return nil
        case .mirror: return "tabMirror"
        case .clips: return "tabClips"
        case .shelf: return "tabShelf"
        case .study: return "tabStudy"
        case .mac: return "tabMac"
        }
    }
    static var visible: [Page] { allCases.filter { $0.key.map(Prefs.on) ?? true } }
    var icon: String {
        switch self {
        case .home: return "music.note.house.fill"
        case .mirror: return "camera.fill"
        case .clips: return "doc.on.clipboard.fill"
        case .shelf: return "tray.fill"
        case .study: return "book.fill"
        case .mac: return "gauge.with.dots.needle.50percent"
        }
    }
    var name: String {
        switch self {
        case .home: return L("الرئيسية", "Home")
        case .mirror: return L("المرآة", "Mirror")
        case .clips: return L("النسخ", "Clipboard")
        case .shelf: return L("رف الملفات", "File shelf")
        case .study: return L("الدراسة", "Study")
        case .mac: return L("أرقام الماك", "Mac stats")
        }
    }
}

struct TopRow: View {
    @ObservedObject var model = NotchModel.shared
    @ObservedObject var stats = StatsService.shared
    @ObservedObject var shelf = ShelfService.shared
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Page.visible, id: \.self) { p in
                    Button { withAnimation(NotchModel.spring) { model.page = p } } label: {
                        Image(systemName: p.icon).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(model.page == p ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.5)))
                            .frame(width: 28, height: 22)
                            .background(.white.opacity(model.page == p ? 0.12 : 0), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).help(p.name).accessibilityLabel(p.name)
                }
                Spacer(minLength: 0)
            }.padding(.leading, 18).frame(maxWidth: .infinity)
            Color.clear.frame(width: model.notch.width)
            HStack(spacing: 9) {
                Spacer(minLength: 0)
                if let h = stats.headphoneText { reading("headphones", h) }
                reading("cpu", "\(Int(stats.cpu * 100))%", hot: stats.cpu > 0.85)
                reading("memorychip", "\(Int(stats.memory * 100))%", hot: stats.memory > 0.9)
            }.padding(.trailing, 18).frame(maxWidth: .infinity)
        }.frame(height: model.notch.height)
    }
    private func reading(_ icon: String, _ text: String, hot: Bool = false) -> some View {
        HStack(spacing: 3) { Image(systemName: icon); Text(text).monospacedDigit() }
            .font(.system(size: 9.5, weight: .semibold, design: .rounded)).foregroundStyle(hot ? Look.coral : .white.opacity(0.65)).fixedSize()
    }
}
