import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI

/// The app window: the main switch, and every setting in one place.
struct ControlView: View {
    enum Section: CaseIterable {
        case home, notch, music, alerts, tools, access
        var name: String {
            switch self {
            case .home: return L("الرئيسية", "Home")
            case .notch: return L("النوتش والتابات", "Notch & Tabs")
            case .music: return L("الموسيقى", "Music")
            case .alerts: return L("الصوت والتنبيهات", "Sound & Alerts")
            case .tools: return L("النسخ والدراسة", "Clips & Study")
            case .access: return L("الأذونات", "Permissions")
            }
        }
        var icon: String {
            switch self {
            case .home: return "power"
            case .notch: return "rectangle.topthird.inset.filled"
            case .music: return "music.note"
            case .alerts: return "speaker.wave.2.fill"
            case .tools: return "doc.on.clipboard.fill"
            case .access: return "lock.shield.fill"
            }
        }
    }
    @State private var section = Section.home
    @AppStorage("enabled") private var enabled = true
    @AppStorage("language") private var language = "en"
    init(start: Section = .home) { _section = State(initialValue: start) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch section {
                case .home: HomePane(go: { section = $0 })
                case .notch: NotchPane().disabled(!enabled)
                case .music: MusicPane().disabled(!enabled)
                case .alerts: AlertsPane().disabled(!enabled)
                case .tools: ToolsPane().disabled(!enabled)
                case .access: AccessPane()
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 700, height: 500)
        .environment(\.layoutDirection, Lang.direction)
        .environment(\.locale, Lang.locale)
        .tint(Look.coral)
        .id(language)       // every text is read again after a change
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lamha").font(.system(size: 15, weight: .bold))
                    HStack(spacing: 4) {
                        Circle().fill(enabled ? .green : .secondary).frame(width: 6, height: 6)
                        Text(enabled ? L("شغّال", "On") : L("مطفي", "Off")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }.padding(.bottom, 14)
            ForEach(Section.allCases, id: \.self) { s in
                Button { section = s } label: {
                    HStack(spacing: 8) {
                        Image(systemName: s.icon).font(.system(size: 12, weight: .semibold)).frame(width: 18)
                            .foregroundStyle(section == s ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.secondary))
                        Text(s.name).font(.system(size: 13, weight: section == s ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(height: 31)
                    .background(.primary.opacity(section == s ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(section == s ? .isSelected : [])
            }
            Spacer()
            Picker("Language", selection: $language) { Text("English").tag("en"); Text("العربية").tag("ar") }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel(L("اللغة", "Language"))
                .onChange(of: language) { _, _ in AppDelegate.shared.nameMenu() }
        }.padding(.horizontal, 12).padding(.top, 40).padding(.bottom, 12).frame(width: 190)
    }
}

private struct HomePane: View {
    let go: (ControlView.Section) -> Void
    @AppStorage("enabled") private var enabled = true
    @AppStorage("replaceSystemHUD") private var replace = false
    @ObservedObject private var tap = KeyTap.shared
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Button { AppDelegate.shared.setEnabled(!enabled) } label: {
                ZStack {
                    Circle().fill(enabled ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.primary.opacity(0.08)))
                        .shadow(color: enabled ? Look.coral.opacity(0.45) : .clear, radius: 18, y: 6)
                    Image(systemName: "power").font(.system(size: 42, weight: .semibold)).foregroundStyle(enabled ? .black : .secondary)
                }.frame(width: 116, height: 116).contentShape(Circle())
            }.buttonStyle(.plain).accessibilityLabel(enabled ? L("أطفئ Lamha", "Turn Lamha off") : L("شغّل Lamha", "Turn Lamha on"))
            VStack(spacing: 5) {
                Text(enabled ? L("\u{200F}Lamha شغّال", "Lamha is on") : L("\u{200F}Lamha مطفي", "Lamha is off")).font(.system(size: 21, weight: .bold))
                Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 380)
            }
            if enabled, replace, !tap.active {
                Button(L("مؤشر Apple لسا ظاهر لأن الإذن ناقص. افتح الأذونات", "Apple's overlay still shows because a permission is missing. Open Permissions")) { go(.access) }.foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            HStack {
                Toggle(L("شغّل التطبيق مع بداية الماك", "Open at login"), isOn: $login).toggleStyle(.switch).controlSize(.small).onChange(of: login) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch {}
                    login = SMAppService.mainApp.status == .enabled
                }
                Spacer()
                Button(L("إنهاء التطبيق", "Quit Lamha")) { NSApp.terminate(nil) }
            }
        }.padding(22).animation(.easeInOut(duration: 0.25), value: enabled)
    }
    private var note: String {
        if !enabled { return L("النوتش والصوت والسطوع رجعوا لنظام Apple الأصلي. إعداداتك محفوظة وبترجع لما تشغّله.", "The notch, volume and brightness are back to Apple's own. Your settings are saved for when you turn it on again.") }
        return tap.active ? L("النوتش شغّال، ومؤشر الصوت والسطوع بيظهر فيه بدل تبع Apple.", "The notch is live, and shows volume and brightness in place of Apple's overlay.") : L("النوتش شغّال.", "The notch is live.")
    }
}

private struct NotchPane: View {
    @AppStorage("openOnHover") private var hover = false
    @AppStorage("swipeTracks") private var swipe = true
    @AppStorage("haptics") private var haptics = true
    var body: some View {
        Form {
            Section(L("الفتح والحركة", "Opening and gestures")) {
                Toggle(L("افتح النوتش عند مرور الماوس (بدون كبسة)", "Open on hover (no click)"), isOn: $hover)
                Toggle(L("غيّر الأغنية بالسحب يمين أو يسار", "Swipe left or right to change track"), isOn: $swipe)
                Toggle(L("اهتزاز عند الفتح وتغيير الأغنية", "Haptics when opening and changing track"), isOn: $haptics)
            }
            Section(L("التابات الظاهرة", "Visible tabs")) {
                ForEach(Page.allCases.filter { $0.key != nil }, id: \.self) { TabToggle(page: $0) }
            }
        }
    }
}
private struct TabToggle: View {
    let page: Page
    @AppStorage private var on: Bool
    init(page: Page) { self.page = page; _on = AppStorage(wrappedValue: true, page.key ?? "") }
    var body: some View {
        Toggle(isOn: $on) { Label(page.name, systemImage: page.icon) }.onChange(of: on) { _, v in
            if page == .clips, !v { ClipboardService.shared.clear() }
            NotchModel.shared.prefsChanged()
        }
    }
}

private struct MusicPane: View {
    @AppStorage("showMedia") private var showMedia = true
    @AppStorage("showSystemMedia") private var showSystem = true
    @AppStorage("showIcon") private var showIcon = true
    @AppStorage("showWaves") private var showWaves = true
    @AppStorage("showLyrics") private var showLyrics = true
    @AppStorage("lyricsShift") private var shift = 0.0
    private func refresh() { withAnimation(NotchModel.spring) { NotchModel.shared.prefsChanged() } }
    var body: some View {
        Form {
            Section(L("المشغّل", "Player")) {
                Toggle(L("الموسيقى في النوتش", "Music in the notch"), isOn: $showMedia).onChange(of: showMedia) { _, _ in MediaService.shared.objectWillChange.send() }
                Toggle(L("صوت المتصفح وباقي التطبيقات", "Sound from browsers and other apps"), isOn: $showSystem).onChange(of: showSystem) { _, on in
                    SystemMedia.shared.sync()
                    if !on { MediaService.shared.dropSystem() }
                }
            }
            Section {
                Toggle(L("غلاف الأغنية أو أيقونة التطبيق", "Cover art or app icon"), isOn: $showIcon).onChange(of: showIcon) { _, _ in refresh() }
                Toggle(L("الموجات الصوتية", "Sound waves"), isOn: $showWaves).onChange(of: showWaves) { _, _ in refresh() }
            } header: { Text(L("شكل النوتش وهو مسكّر", "Closed notch")) } footer: {
                Text(L("الجهة المخفية بتنضم للنوتش. السحب والكبس بيضلوا شغّالين حتى لو أخفيت الثنتين.", "A hidden side folds into the notch. Swipes and clicks keep working even with both hidden.")).font(.caption).foregroundStyle(.secondary)
            }.disabled(!showMedia)
            Section {
                Toggle(L("كلمات الأغنية تحت النوتش", "Lyrics below the notch"), isOn: $showLyrics).onChange(of: showLyrics) { _, _ in LyricsService.shared.update() }
                Stepper(value: $shift, in: -3...3, step: 0.25) {
                    LabeledContent(L("توقيت الكلمات", "Lyrics timing"), value: shift == 0 ? L("عادي", "Normal") : String(format: shift > 0 ? L("أبكر %.2f ث", "%.2f s earlier") : L("أبطأ %.2f ث", "%.2f s later"), abs(shift)))
                }.disabled(!showLyrics).onChange(of: shift) { _, _ in LyricsService.shared.update() }
            } header: { Text(L("الكلمات", "Lyrics")) } footer: {
                Text(L("لـ Spotify و Apple Music. اسم الأغنية والفنان بينبعتوا لموقع lrclib.net حتى يجيب الكلمات.", "For Spotify and Apple Music. The title and artist are sent to lrclib.net to find the lyrics.")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct AlertsPane: View {
    @AppStorage("replaceSystemHUD") private var replace = false
    @AppStorage("showHUD") private var showHUD = true
    @AppStorage("showBattery") private var showBattery = true
    @AppStorage("showDevice") private var showDevice = true
    @AppStorage("showModes") private var showModes = true
    @AppStorage("showUnlock") private var showUnlock = true
    @ObservedObject private var tap = KeyTap.shared
    var body: some View {
        Form {
            Section(L("الصوت والسطوع", "Volume and brightness")) {
                Toggle(L("أظهرهم في النوتش", "Show them in the notch"), isOn: $showHUD)
                Toggle(L("استبدل مؤشر Apple", "Replace Apple's overlay"), isOn: $replace).onChange(of: replace) { _, on in
                    if on, !AXIsProcessTrusted() { tap.requestAccess() }
                    tap.sync()
                }
            }
            Section(L("التنبيهات", "Alerts")) {
                Toggle(L("الشحن والبطارية", "Charging and battery"), isOn: $showBattery)
                Toggle(L("توصيل السماعات", "Headphones connecting"), isOn: $showDevice)
                Toggle(L("تغيير الأوضاع (طيران، عدم إزعاج، شخصي)", "Mode changes (Airplane, Do Not Disturb, Personal)"), isOn: $showModes)
                Toggle(L("ترحيب عند فتح القفل", "Welcome after unlocking"), isOn: $showUnlock)
            }
        }
    }
}

private struct ToolsPane: View {
    @ObservedObject private var clip = ClipboardService.shared
    @ObservedObject private var study = StudyTimer.shared
    @ObservedObject private var shelf = ShelfService.shared
    @AppStorage("studySound") private var sound = true
    var body: some View {
        Form {
            Section(L("النسخ والملفات", "Clipboard and files")) {
                LabeledContent(L("أشياء منسوخة: \(clip.items.count)", "Copied items: \(clip.items.count)")) { Button(L("امسحها", "Clear")) { clip.clear() }.disabled(clip.items.isEmpty) }
                LabeledContent(L("ملفات على الرف: \(shelf.files.count)", "Files on the shelf: \(shelf.files.count)")) { Button(L("فضّي الرف", "Empty shelf")) { shelf.clear() }.disabled(shelf.files.isEmpty) }
            }
            Section(L("الدراسة", "Study")) {
                Picker(L("التركيز / الاستراحة بالدقايق", "Focus / break, in minutes"), selection: Binding(get: { study.plan }, set: { study.choose($0) })) {
                    ForEach(StudyTimer.Plan.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).disabled(study.active)
                Toggle(L("صوت عند نهاية كل جولة", "Sound at the end of each round"), isOn: $sound)
                LabeledContent(L("جلسات اليوم: \(study.today.sessions)، دقايق: \(study.today.minutes)", "Sessions today: \(study.today.sessions), minutes: \(study.today.minutes)")) {
                    Button(L("صفّر اليوم", "Reset today")) { study.clearToday() }.disabled(study.today.sessions == 0)
                }
            }
        }.onAppear { study.loadToday() }
    }
}

private struct AccessPane: View {
    @ObservedObject private var cal = CalendarService.shared
    @ObservedObject private var modes = ModeService.shared
    @State private var trusted = AXIsProcessTrusted()
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()
    var body: some View {
        Form {
            Section {
                row(L("تسهيلات الاستخدام", "Accessibility"), L("حتى تتحكم كبسات الصوت والسطوع بمؤشر النوتش.", "Lets the volume and brightness keys drive the notch."), trusted, "Privacy_Accessibility")
                row(L("الكاميرا", "Camera"), L("للمرآة والصور. بتشتغل بس وتاب المرآة مفتوح.", "For the mirror and photos. It only runs while the Mirror tab is open."), camera, "Privacy_Camera") {
                    if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { AVCaptureDevice.requestAccess(for: .video) { _ in } }
                    else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) }
                }
                row(L("التقويم", "Calendar"), L("حتى تظهر مواعيدك في النوتش.", "Shows your events in the notch."), cal.granted, "Privacy_Calendars") { cal.request() }
                row(L("الوصول الكامل للقرص (اختياري)", "Full Disk Access (optional)"), L("حتى يظهر اسم وضع التركيز بالضبط.", "Shows the exact name of the active Focus."), modes.canReadNames, "Privacy_AllFiles")
                row(L("التحكم بـ Spotify و Music", "Control Spotify and Music"), L("بتلاقيه تحت «الأتمتة».", "Listed under Automation."), !MediaService.shared.accessDenied, "Privacy_Automation")
            } footer: { Text(L("الأذونات بتتغيّر من إعدادات النظام بس، وبتضل محفوظة لما تطفي Lamha.", "Permissions only change in System Settings, and are kept while Lamha is off.")).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { cal.reload() }
        .onReceive(tick) { _ in trusted = AXIsProcessTrusted(); camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    }
    private func row(_ name: String, _ why: String, _ ok: Bool, _ pane: String, ask: (() -> Void)? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) { Text(name); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if ok { Label(L("مفعّل", "Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Button(L("فعّل", "Allow")) { if let ask { ask() } else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!) } } }
        }
    }
}
