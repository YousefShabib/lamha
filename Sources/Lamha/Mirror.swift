import AVFoundation
import SwiftUI

/// The camera itself. Everything on the session happens on one background queue, so the notch never waits for it.
final class CameraRig: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "lamha.camera")
    var onPhoto: (@Sendable (CGImage?) -> Void)?

    func start(_ camera: AVCaptureDevice, done: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.sessionPreset = .high       // the photo has the same framing as the mirror
            if let i = try? AVCaptureDeviceInput(device: camera), session.canAddInput(i) { session.addInput(i) }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            let ok = !session.inputs.isEmpty
            if ok, !session.isRunning { session.startRunning() }
            done(ok && session.isRunning)
        }
    }
    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.inputs.forEach(session.removeInput)      // lets go of the camera, and its light goes off
        }
    }
    func snap() {
        queue.async { [self] in
            guard session.isRunning, let c = output.connection(with: .video), c.isActive else { onPhoto?(nil); return }
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }
    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        onPhoto?(error == nil ? photo.cgImageRepresentation() : nil)
    }
}

/// The mirror tab: live camera, and photos that wait in memory until they are saved or removed.
@MainActor final class MirrorService: ObservableObject {
    static let shared = MirrorService()
    struct Photo: Identifiable, @unchecked Sendable {
        let id = UUID(), date = Date()
        let full: CGImage, thumb: NSImage
        var saved = false
    }
    enum Trouble { case denied, noCamera, failed }

    @Published private(set) var photos: [Photo] = []       // oldest first
    @Published private(set) var live = false
    @Published private(set) var trouble: Trouble?
    @Published private(set) var saveFailed = false
    @Published private(set) var cameras: [AVCaptureDevice] = []
    @Published private(set) var current: String?
    @Published private(set) var flash = 0
    @Published private(set) var sample: NSImage?            // demo picture in place of the camera
    @Published private(set) var micOn = false
    @Published private(set) var micLevel = 0.0
    @Published var flipped = UserDefaults.standard.bool(forKey: "mirrorFlipped") {
        didSet { UserDefaults.standard.set(flipped, forKey: "mirrorFlipped") }
    }
    let rig = CameraRig()
    private var wanted = false
    private var recorder: AVAudioRecorder?
    private var micTimer: Timer?

    private init() {
        rig.onPhoto = { image in DispatchQueue.main.async { MainActor.assumeIsolated { MirrorService.shared.arrived(image) } } }
        for n in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MirrorService.shared.devicesChanged() }
            }
        }
    }

    // MARK: Camera. It only runs while its tab is on screen.
    func setActive(_ on: Bool) {
        guard on != wanted else { return }
        wanted = on
        if on { open() } else { live = false; rig.stop(); setMic(false) }
    }
    private func open() {
        guard sample == nil else { live = true; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { if MirrorService.shared.wanted { MirrorService.shared.open() } } }
            }
        default: trouble = .denied
        }
    }
    private func run() {
        listCameras()
        let saved = UserDefaults.standard.string(forKey: "mirrorCamera")
        guard let c = cameras.first(where: { $0.uniqueID == saved }) ?? cameras.first else { trouble = .noCamera; live = false; return }
        trouble = nil
        current = c.uniqueID
        rig.start(c) { ok in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let s = MirrorService.shared
                guard s.wanted else { return }
                withAnimation(.easeOut(duration: 0.25)) { s.live = ok }
                if !ok { s.trouble = .failed }
            } }
        }
    }
    private func listCameras() {
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
            .sorted { ($0.deviceType == .builtInWideAngleCamera ? 0 : 1) < ($1.deviceType == .builtInWideAngleCamera ? 0 : 1) }
    }
    private func devicesChanged() {
        guard wanted, sample == nil, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        listCameras()
        if !cameras.contains(where: { $0.uniqueID == current }) { run() }
    }
    func nextCamera() {
        guard cameras.count > 1 else { return }
        let i = cameras.firstIndex { $0.uniqueID == current } ?? 0
        UserDefaults.standard.set(cameras[(i + 1) % cameras.count].uniqueID, forKey: "mirrorCamera")
        live = false
        run()
    }
    var cameraName: String { cameras.first { $0.uniqueID == current }?.localizedName ?? "" }

    // MARK: Photos
    func snap() {
        guard live else { return }
        NotchModel.shared.tapHaptic()
        flash += 1
        if let sample { arrived(sample.cgImage(forProposedRect: nil, context: nil, hints: nil)) } else { rig.snap() }
    }
    private func arrived(_ image: CGImage?) {
        guard let image else { return }
        // Like a mirror unless flipped: the photo looks exactly as it did on screen.
        guard let full = flipped || sample != nil ? image : Self.draw(image, width: image.width, mirrored: true),
              let small = Self.draw(full, width: 240, mirrored: false) else { return }
        withAnimation(NotchModel.spring) { photos.append(Photo(full: full, thumb: NSImage(cgImage: small, size: .zero))) }
    }
    private static func draw(_ i: CGImage, width: Int, mirrored: Bool) -> CGImage? {
        let h = max(i.height * width / max(i.width, 1), 1)
        let space = i.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        if mirrored { c.translateBy(x: CGFloat(width), y: 0); c.scaleBy(x: -1, y: 1) }
        c.draw(i, in: CGRect(x: 0, y: 0, width: width, height: h))
        return c.makeImage()
    }

    func remove(_ id: UUID) { withAnimation(NotchModel.spring) { photos.removeAll { $0.id == id } }; if photos.isEmpty { saveFailed = false } }
    func clear() { withAnimation(NotchModel.spring) { photos = [] }; saveFailed = false; PhotoWindow.shared.close() }
    var unsaved: Int { photos.filter { !$0.saved }.count }

    /// Writes JPEG files to `folder`, the Desktop unless a check asks otherwise. The photos stay in the queue, marked as saved.
    func save(_ ids: [UUID], to folder: URL? = nil) {
        guard let folder = folder ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return }
        let list = photos.filter { ids.contains($0.id) && !$0.saved }
        guard !list.isEmpty else { return }
        // In the background: the first time, macOS asks about the Desktop and waits for the answer.
        DispatchQueue.global(qos: .userInitiated).async {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            var done = Set<UUID>()
            for p in list {
                guard let d = NSBitmapImageRep(cgImage: p.full).representation(using: .jpeg, properties: [.compressionFactor: 0.95]) else { continue }
                // .withoutOverwriting: two photos of the same second get a number instead of replacing each other.
                for n in 1...99 {
                    let url = folder.appendingPathComponent("Lamha \(f.string(from: p.date))\(n > 1 ? " (\(n))" : "").jpg")
                    if FileManager.default.fileExists(atPath: url.path) { continue }
                    if (try? d.write(to: url, options: .withoutOverwriting)) != nil { done.insert(p.id) }
                    break
                }
            }
            let ok = done
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let s = MirrorService.shared
                withAnimation(NotchModel.spring) {
                    for i in s.photos.indices where ok.contains(s.photos[i].id) { s.photos[i].saved = true }
                    s.saveFailed = ok.count < list.count
                }
                if !ok.isEmpty { NotchModel.shared.tapHaptic() }
            } }
        }
    }

    // MARK: Microphone check. Only the level is read; the sound itself goes to /dev/null.
    func setMic(_ on: Bool) {
        micTimer?.invalidate(); micTimer = nil
        recorder?.stop(); recorder = nil
        micOn = false; micLevel = 0
        guard on, wanted else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                if ok { DispatchQueue.main.async { MainActor.assumeIsolated { MirrorService.shared.setMic(true) } } }
            }
            return
        default:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            return
        }
        guard let r = try? AVAudioRecorder(url: URL(fileURLWithPath: "/dev/null"),
                                           settings: [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1]) else { return }
        r.isMeteringEnabled = true
        guard r.record() else { return }
        recorder = r; micOn = true
        micTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
            MainActor.assumeIsolated {
                let s = MirrorService.shared
                guard let r = s.recorder else { return }
                r.updateMeters()
                s.micLevel = Double(min(max((r.averagePower(forChannel: 0) + 50) / 45, 0), 1))
            }
        }
    }

    // MARK: Demo and checks: a drawn picture, never the real camera
    func loadDemo(photos n: Int) {
        let r = NSRect(x: 0, y: 0, width: 1280, height: 720)
        let i = NSImage(size: r.size, flipped: false) { _ in
            NSGradient(colors: [NSColor(srgbRed: 0.20, green: 0.26, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.93, green: 0.62, blue: 0.48, alpha: 1)])!.draw(in: r, angle: 50)
            NSColor(srgbRed: 0.16, green: 0.17, blue: 0.27, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 390, y: -160, width: 500, height: 420), xRadius: 200, yRadius: 200).fill()
            NSColor(srgbRed: 0.98, green: 0.80, blue: 0.67, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 515, y: 235, width: 250, height: 310)).fill()
            return true
        }
        guard let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 720, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
        i.draw(in: r)
        NSGraphicsContext.restoreGraphicsState()
        sample = NSImage(cgImage: b.cgImage!, size: r.size)
        for _ in 0..<n { arrived(b.cgImage) }
        if photos.count > 1 { photos[0].saved = true }
    }
    /// Real camera, two quick photos; prints sizes only and keeps nothing. Waits a while for the permission.
    func check(_ tries: Int = 80) {
        setActive(true)
        guard live || tries == 0 else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.check(tries - 1) }; return }
        print("live:", live, "cameras:", cameras.count, "trouble:", trouble.map { "\($0)" } ?? "none")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.snap(); self.snap() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            print("photos:", self.photos.map { "\($0.full.width)x\($0.full.height)" })
            self.photos = []; self.setActive(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print("camera released:", !self.rig.session.isRunning); fflush(stdout); NSApp.terminate(nil) }
        }
    }
    func checkSaving(_ folder: URL) {
        save(photos.map(\.id), to: folder)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            print("unsaved after saving:", self.unsaved, "files:", (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? []); fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}

// MARK: The tab
private struct CameraView: NSViewRepresentable {
    let session: AVCaptureSession, mirrored: Bool
    final class Preview: NSView {
        let video: AVCaptureVideoPreviewLayer
        var mirrored = true { didSet { applyMirror() } }
        init(_ s: AVCaptureSession) {
            video = AVCaptureVideoPreviewLayer(session: s)
            super.init(frame: .zero)
            wantsLayer = true
            video.videoGravity = .resizeAspectFill
            layer?.addSublayer(video)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            video.frame = bounds
            CATransaction.commit()
            applyMirror()
        }
        func applyMirror() {
            guard let c = video.connection, c.isVideoMirroringSupported else { return }
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = mirrored
        }
    }
    func makeNSView(context: Context) -> Preview { let v = Preview(session); v.mirrored = mirrored; return v }
    func updateNSView(_ v: Preview, context: Context) { v.mirrored = mirrored }
}

struct MirrorCard: View {
    @ObservedObject var mirror = MirrorService.shared
    @ObservedObject var light = EdgeLight.shared
    @State private var showLight = UserDefaults.standard.string(forKey: "LAMHA_SIDE") == "light"
    @State private var sure = false
    @State private var flashing = false
    static let picture = CGSize(width: 384, height: 216)

    var body: some View {
        HStack(spacing: 10) {
            picture
            VStack(spacing: 8) {
                HStack(spacing: 5) {
                    side("photo.on.rectangle", L("الصور", "Photos"), !showLight) { showLight = false }
                    side("light.max", L("الإضاءة", "Light"), showLight) { showLight = true }
                }
                if showLight { LightControls() } else { queue }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func side(_ icon: String, _ name: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { act() } } label: {
            Label(name, systemImage: icon).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.55)))
                .frame(maxWidth: .infinity).frame(height: 24).background(.white.opacity(on ? 0.13 : 0.05), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    // MARK: Live picture
    private var picture: some View {
        ZStack {
            Look.card
            if let s = mirror.sample { Image(nsImage: s).resizable().aspectRatio(contentMode: .fill).scaleEffect(x: mirror.flipped ? -1 : 1) }
            else if mirror.live { CameraView(session: mirror.rig.session, mirrored: !mirror.flipped).transition(.opacity) }
            else { waiting }
            Color.white.opacity(flashing ? 0.75 : 0).allowsHitTesting(false)
        }
        .frame(width: Self.picture.width, height: Self.picture.height)
        .overlay(alignment: .bottom) { if mirror.live { controls } }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onChange(of: mirror.flash) { _, _ in
            flashing = true
            withAnimation(.easeOut(duration: 0.35)) { flashing = false }
        }
    }
    @ViewBuilder private var waiting: some View {
        VStack(spacing: 9) {
            Image(systemName: mirror.trouble == nil ? "camera.fill" : "video.slash.fill").font(.system(size: 24)).foregroundStyle(Look.accent)
            Text(message).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            if mirror.trouble == .denied {
                Button(L("افتح الإعدادات", "Open Settings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6).background(.white.opacity(0.12), in: Capsule())
            }
        }.padding(20)
    }
    private var message: String {
        switch mirror.trouble {
        case .denied: return L("اسمح لـ Lamha بالكاميرا من إعدادات الخصوصية", "Allow Lamha to use the camera in Privacy settings")
        case .noCamera: return L("ما في كاميرا موصولة", "No camera found")
        case .failed: return L("الكاميرا ما اشتغلت. ممكن تطبيق ثاني بيستخدمها", "The camera did not start. Another app may be using it")
        case nil: return L("عم تفتح الكاميرا…", "Starting the camera…")
        }
    }
    private var controls: some View {
        ZStack {
            HStack(spacing: 6) {
                round("arrow.left.and.right.righttriangle.left.righttriangle.right.fill", L("اعكس الصورة", "Flip the picture"), mirror.flipped) { mirror.flipped.toggle() }
                if mirror.cameras.count > 1 { round("arrow.triangle.2.circlepath.camera.fill", mirror.cameraName, false) { mirror.nextCamera() } }
                Spacer()
                if mirror.micOn { MicMeter(level: mirror.micLevel) }
                round(mirror.micOn ? "mic.fill" : "mic", L("افحص المايك", "Check the microphone"), mirror.micOn) { mirror.setMic(!mirror.micOn) }
                round("light.max", L("إضاءة الشاشة", "Screen light"), light.on) { light.toggle(); showLight = light.on || showLight }
            }
            Button { mirror.snap(); showLight = false } label: {
                ZStack { Circle().stroke(.white, lineWidth: 3); Circle().fill(.white).padding(5) }.frame(width: 44, height: 44).contentShape(Circle())
            }.buttonStyle(.plain).help(L("صوّر", "Take a photo")).accessibilityLabel(L("صوّر", "Take a photo"))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
    }
    private func round(_ icon: String, _ name: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(on ? .black : .white).frame(width: 29, height: 29)
                .background(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.black.opacity(0.45)), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }

    // MARK: Queue
    @ViewBuilder private var queue: some View {
        if mirror.photos.isEmpty {
            VStack(spacing: 7) {
                Image(systemName: "photo.stack").font(.system(size: 21)).foregroundStyle(Look.accent)
                Text(L("صورك بتستنى هون لحد ما تحفظها", "Photos wait here until you save them")).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                    ForEach(mirror.photos.reversed()) { thumb($0) }
                }
            }.frame(maxHeight: .infinity)
            if mirror.saveFailed {
                Text(L("ما انحفظت. اسمح لـ Lamha بسطح المكتب", "Not saved. Allow Lamha to use the Desktop")).font(.system(size: 9)).foregroundStyle(Look.coral).lineLimit(2)
            }
            HStack(spacing: 5) {
                Button { mirror.save(mirror.photos.map(\.id)) } label: {
                    Label(mirror.unsaved == 0 ? L("محفوظة", "Saved") : L("احفظ الكل", "Save all"), systemImage: mirror.unsaved == 0 ? "checkmark" : "square.and.arrow.down")
                        .font(.system(size: 10.5, weight: .bold)).foregroundStyle(mirror.unsaved == 0 ? .white.opacity(0.5) : .black).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 27)
                        .background(mirror.unsaved == 0 ? AnyShapeStyle(.white.opacity(0.08)) : AnyShapeStyle(Look.accent), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(mirror.unsaved == 0).help(L("على سطح المكتب", "To the Desktop"))
                // Unsaved photos are gone for good, so ask once more.
                Button {
                    if sure || mirror.unsaved == 0 { sure = false; mirror.clear() }
                    else { sure = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { sure = false } }
                } label: {
                    Group { if sure { Text(L("أكيد؟", "Sure?")) } else { Image(systemName: "trash") } }.font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(sure ? .white : .white.opacity(0.65)).frame(width: sure ? 46 : 30, height: 27)
                        .background(sure ? AnyShapeStyle(Color.red.opacity(0.75)) : AnyShapeStyle(.white.opacity(0.1)), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).help(L("احذف كل الصور", "Remove all photos")).accessibilityLabel(L("احذف كل الصور", "Remove all photos"))
            }
        }
    }
    private func thumb(_ p: MirrorService.Photo) -> some View {
        Button { PhotoWindow.shared.open(p.id) } label: {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                .overlay { Image(nsImage: p.thumb).resizable().aspectRatio(contentMode: .fill) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if p.saved { Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.white, .green).padding(3) }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(L("افتحها كبيرة", "Open it large")).accessibilityLabel(L("صورة", "Photo"))
            .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
}

private struct MicMeter: View {
    let level: Double
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { i in
                Capsule().fill(Double(i) < level * 8 ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.3))).frame(width: 3, height: 12)
            }
        }.padding(.horizontal, 8).frame(height: 29).background(.black.opacity(0.45), in: Capsule())
    }
}

// MARK: One photo, large, in the middle of the screen
@MainActor final class PhotoWindow: NSObject, ObservableObject {
    static let shared = PhotoWindow()
    @Published var id: UUID?
    private var window: Panel?

    final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ s: Any?) { PhotoWindow.shared.close() }
        override func keyDown(with e: NSEvent) {
            let w = PhotoWindow.shared
            switch e.keyCode {
            case 53: w.close()
            case 123: w.move(-1)
            case 124: w.move(1)
            case 51, 117: w.removeCurrent()
            case 36, 76: w.saveCurrent()
            default: super.keyDown(with: e)
            }
        }
    }

    func open(_ photo: UUID) {
        id = photo
        guard let screen = NSScreen.withNotch else { return }
        let f = screen.frame
        let w = min(f.width * 0.56, 960).rounded(), size = CGSize(width: w, height: (w * 9 / 16).rounded() + 56)
        if window == nil {
            let p = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)     // above the screen light
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
            p.contentView = ClickThroughHost(rootView: PhotoView())
            window = p
        }
        if window?.isVisible != true {
            // In the middle, but clear of the open notch, so more photos can be taken next to it.
            let m = NotchModel.shared
            let top = f.maxY - (m.expanded ? m.bodySize(mediaActive: false).height + 14 : 0)
            let y = max(min(f.midY - size.height / 2, top - size.height), f.minY + 12)
            window?.setFrame(CGRect(x: f.midX - w / 2, y: y, width: w, height: size.height), display: true)
        }
        window?.makeKeyAndOrderFront(nil)
    }
    func close() { window?.orderOut(nil); id = nil }
    private var index: Int? { MirrorService.shared.photos.firstIndex { $0.id == id } }
    func move(_ by: Int) {
        let p = MirrorService.shared.photos
        guard let i = index, p.indices.contains(i + by) else { return }
        id = p[i + by].id
    }
    func saveCurrent() { if let id { MirrorService.shared.save([id]) } }
    func removeCurrent() {
        guard let i = index, let old = id else { return }
        let p = MirrorService.shared.photos
        let next = i + 1 < p.count ? p[i + 1].id : i > 0 ? p[i - 1].id : nil
        if let next { id = next } else { close() }
        MirrorService.shared.remove(old)
    }
}

private struct PhotoView: View {
    @ObservedObject var window = PhotoWindow.shared
    @ObservedObject var mirror = MirrorService.shared
    @AppStorage("language") private var language = "en"
    var body: some View {
        let i = mirror.photos.firstIndex { $0.id == window.id }
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let i { Image(decorative: mirror.photos[i].full, scale: 1).resizable().aspectRatio(contentMode: .fit) }
                HStack {
                    arrow("chevron.left", L("السابقة", "Previous"), i.map { $0 > 0 } ?? false) { window.move(-1) }
                    Spacer()
                    arrow("chevron.right", L("التالية", "Next"), i.map { $0 + 1 < mirror.photos.count } ?? false) { window.move(1) }
                }.padding(12)
            }
            HStack(spacing: 10) {
                button("xmark", L("سكّر", "Close")) { window.close() }
                if let i { Text("\(i + 1) / \(mirror.photos.count)").font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.6)) }
                Spacer()
                if mirror.saveFailed { Text(L("ما انحفظت. اسمح لـ Lamha بسطح المكتب", "Not saved. Allow Lamha to use the Desktop")).font(.system(size: 11)).foregroundStyle(Look.coral) }
                button("trash", L("احذف", "Delete")) { window.removeCurrent() }
                let saved = i.map { mirror.photos[$0].saved } ?? false
                Button { window.saveCurrent() } label: {
                    Label(saved ? L("انحفظت على سطح المكتب", "Saved to Desktop") : L("احفظ على سطح المكتب", "Save to Desktop"), systemImage: saved ? "checkmark" : "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .bold)).foregroundStyle(saved ? .green : .black).padding(.horizontal, 16).frame(height: 34)
                        .background(saved ? AnyShapeStyle(.white.opacity(0.1)) : AnyShapeStyle(Look.accent), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(saved)
            }.padding(.horizontal, 14).frame(height: 56)
        }
        .background(Color(white: 0.09)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .environment(\.colorScheme, .dark).environment(\.layoutDirection, .leftToRight).foregroundStyle(.white).id(language)
    }
    private func arrow(_ icon: String, _ name: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38).background(.black.opacity(0.45), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).opacity(on ? 1 : 0).disabled(!on).accessibilityLabel(name)
    }
    private func button(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34).background(.white.opacity(0.1), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
