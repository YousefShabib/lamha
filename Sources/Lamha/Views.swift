import SwiftUI

enum Look {
    static let apricot = Color(red: 1.0, green: 0.70, blue: 0.42)
    static let coral = Color(red: 0.98, green: 0.45, blue: 0.42)
    static let accent = LinearGradient(colors: [apricot, coral], startPoint: .leading, endPoint: .trailing)
    static let card = Color.white.opacity(0.07)
}

/// Body hanging from the top edge: small outward flares on top, rounded corners below.
struct HangingShape: Shape {
    var flare: CGFloat, radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, radius) } set { flare = newValue.first; radius = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - flare, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + flare), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - radius), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX + flare, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model = NotchModel.shared
    @ObservedObject var media = MediaService.shared
    @ObservedObject var timer = StudyTimer.shared
    @ObservedObject var lyrics = LyricsService.shared
    @AppStorage("language") private var language = "en"

    var body: some View {
        let stretch = model.expanded ? 0 : abs(model.swipe), left = model.swipe < 0
        let base = model.bodySize(mediaActive: media.isActive)
        let size = CGSize(width: base.width + stretch, height: base.height + model.lyricHeight)
        let shape = HangingShape(flare: model.expanded ? 12 : 5, radius: model.expanded ? 30 : 11)
        ZStack(alignment: .top) {
            shape.fill(.black)
                .shadow(color: .black.opacity(model.expanded ? 0.45 : 0), radius: 14, y: 5)
            // A real container, not Group: views that are leaving must share the animated clip.
            ZStack(alignment: .top) {
                if model.expanded {
                    VStack(spacing: 0) { TopRow(); ExpandedView() }
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                } else if let hud = model.hud {
                    HUDView(hud: hud, notch: model.notch).id(hud.kind).transition(.opacity)
                } else if media.isActive || timer.active {
                    LiveView(notch: model.notch).transition(.opacity)
                }
                if !model.expanded { LyricLine().padding(.top, base.height).transition(.opacity) }
            }
            .frame(width: base.width, height: size.height, alignment: .top)
            .padding(left ? .leading : .trailing, stretch)
            .overlay(alignment: left ? .topLeading : .topTrailing) {
                if stretch > 1 {
                    Image(systemName: left ? "backward.fill" : "forward.fill").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Look.accent).opacity(stretch / NotchModel.maxSwipe)
                        .scaleEffect(0.6 + 0.4 * stretch / NotchModel.maxSwipe)
                        .frame(width: 24, height: model.notch.height).padding(.horizontal, 5)
                }
            }
            .clipShape(shape)
        }
        .contentShape(shape)
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { ShelfService.shared.targeted }, set: { ShelfService.shared.targeted = $0 })) { ShelfService.shared.accept($0) }
        .frame(width: size.width, height: size.height)
        .offset(x: model.bodyShift(mediaActive: media.isActive) + (left ? -1 : 1) * stretch / 2)      // grow on one side only
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .leftToRight)
        .foregroundStyle(.white)
        .id(language)       // every text is read again after a change
    }
}

struct Artwork: View {
    @ObservedObject var media = MediaService.shared
    var body: some View {
        if let img = media.artwork {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack { Look.accent; Image(systemName: "music.note").font(.system(size: 11, weight: .bold)) }
        }
    }
}

/// Compact state: art inside a progress ring on one side, sound waves on the other.
/// A running focus timer adds its time beside the art.
struct LiveView: View {
    let notch: CGSize
    @ObservedObject var media = MediaService.shared
    @ObservedObject var timer = StudyTimer.shared
    @ObservedObject var model = NotchModel.shared      // redraws when a setting changes, even while paused
    var body: some View {
        let wings = model.wings(mediaActive: media.isActive)
        let art = media.isActive && Prefs.on("showIcon")      // without it a running timer shows its own ring
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let total = max(media.track?.duration ?? 1, 1), pos = media.position(at: ctx.date), left = timer.left(at: ctx.date)
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    ZStack {
                        if art { Artwork().frame(width: 17, height: 17).clipShape(Circle()) }
                        else { Image(systemName: timer.phase.icon).font(.system(size: 9, weight: .bold)).foregroundStyle(timer.phase.gradient) }
                        Circle().stroke(.white.opacity(0.18), lineWidth: 2)
                        Circle().trim(from: 0, to: !art ? left / timer.total : media.track?.isLive == true ? 1 : pos / total)
                            .stroke(art ? Look.accent : timer.phase.gradient, style: .init(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 23, height: 23).frame(width: 46).opacity(art || timer.active ? 1 : 0)
                    if timer.active {
                        Text(clock(left.rounded(.up))).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(timer.phase.gradient).opacity(timer.running ? 1 : 0.5).fixedSize().frame(width: 42, alignment: .leading)
                    }
                }.frame(width: wings.left, height: notch.height).clipped()
                Spacer(minLength: notch.width)
                Group { if media.isActive, Prefs.on("showWaves") { WaveBars(playing: media.playing).fixedSize() } }.frame(width: 46).frame(width: wings.right, height: notch.height, alignment: .trailing).clipped()
            }
            .frame(height: notch.height)
        }
    }
}

func clock(_ s: Double) -> String {
    let t = Int(max(s, 0))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

struct HUDView: View {
    let hud: HUD, notch: CGSize
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 8).frame(width: 105)
            Spacer(minLength: notch.width)
            trailing.padding(.horizontal, 10).frame(width: 105)
        }
        .frame(height: notch.height)
    }

    @ViewBuilder private var trailing: some View {
        switch hud {
        case .volume(let v, let muted): Meter(value: muted ? 0 : v)
        case .brightness(let v): Meter(value: v)
        case .power(let p, _), .lowBattery(let p):
            Text("\(p)%").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(tint)
        case .device(_, let b?): Text(b).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(tint).fixedSize()
        case .device: Image(systemName: "checkmark.circle.fill").foregroundStyle(tint)
        case .study(let p): Text(L("\(Int(StudyTimer.shared.plan.minutes(p))) دقيقة", "\(Int(StudyTimer.shared.plan.minutes(p))) min")).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
        case .studyDone: Image(systemName: "checkmark.circle.fill").foregroundStyle(tint)
        case .mode(_, _, let on): Text(on ? L("مفعّل", "On") : L("متوقف", "Off")).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
        case .track(_, let f): Image(systemName: f ? "forward.fill" : "backward.fill").foregroundStyle(tint)
        case .unlocked: Image(systemName: "hand.wave.fill").foregroundStyle(tint)
        }
    }
    private var tint: Color {
        switch hud {
        case .power(_, true), .device, .studyDone: return .green
        case .study(let p): return p.colors[0]
        case .lowBattery: return Look.coral
        case .mode(_, _, false): return .white.opacity(0.6)
        default: return Look.apricot
        }
    }
    private var label: String {
        switch hud {
        case .volume(_, let m): return m ? L("صامت", "Muted") : L("الصوت", "Volume")
        case .brightness: return L("السطوع", "Brightness")
        case .power(_, let c): return c ? L("يشحن", "Charging") : L("بطارية", "Battery")
        case .lowBattery: return L("البطارية قليلة", "Low battery")
        case .device(let n, _): return n
        case .study(let p): return p.title
        case .studyDone: return L("خلصت الجولات", "All done")
        case .unlocked: return L("أهلاً", "Welcome")
        case .mode(let n, _, _): return n
        case .track(let t, _): return t
        }
    }
    private var icon: String {
        switch hud {
        case .volume(let v, let m): return m ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness: return "sun.max.fill"
        case .power(_, let c): return c ? "bolt.fill" : "battery.75percent"
        case .lowBattery: return "battery.25percent"
        case .device: return "headphones"
        case .study(let p): return p.icon
        case .studyDone: return "graduationcap.fill"
        case .unlocked: return "lock.open.fill"
        case .mode(_, let i, _): return i
        case .track: return "music.note"
        }
    }
}

/// Segmented level meter, one segment per two key presses.
struct Meter: View {
    let value: Float
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<8, id: \.self) { i in
                let fill = CGFloat(min(max(value * 8 - Float(i), 0), 1))
                Capsule().fill(.white.opacity(0.16))
                    .overlay(alignment: .bottom) { Capsule().fill(Look.accent).frame(height: 13 * fill) }
                    .frame(width: 6, height: 13).clipShape(Capsule())
            }
        }
        .animation(.easeOut(duration: 0.12), value: value)
    }
}

struct ExpandedView: View {
    @ObservedObject var model = NotchModel.shared
    @ObservedObject var media = MediaService.shared
    var body: some View {
        Group {
            switch model.page {
            case .home: home
            case .shelf: full(ShelfCard())
            case .study: full(StudyCard())
            case .mac: MacCard()
            case .clips: ClipboardCard()
            case .mirror: MirrorCard()
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 14)
    }
    private func full(_ v: some View) -> some View {
        v.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private var home: some View {
        HStack(spacing: 10) {
            Group { if media.track != nil { PlayerCard() } else { EmptyPlayer() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            DayCard().frame(width: 188).frame(maxHeight: .infinity)
                .background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

struct PlayerCard: View {
    @ObservedObject var media = MediaService.shared
    @AppStorage("showLyrics") private var showLyrics = true
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 11) {
                Button { media.openPlayer() } label: {
                    Artwork().frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    Text(media.track?.title ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(media.track?.artist ?? "").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 0)
                WaveBars(playing: media.playing).fixedSize()
                if let p = media.track?.player, p != .system {      // lyrics are never looked up for browsers
                    Button {
                        showLyrics.toggle()
                        LyricsService.shared.update()
                        NotchModel.shared.tapHaptic()
                    } label: {
                        Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(showLyrics ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.5)))
                            .contentTransition(.symbolEffect(.replace)).frame(width: 30, height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(showLyrics ? L("أخفي الكلمات", "Hide lyrics") : L("أظهر الكلمات", "Show lyrics")).accessibilityLabel(showLyrics ? L("أخفي الكلمات", "Hide lyrics") : L("أظهر الكلمات", "Show lyrics"))
                }
                if media.track?.player == .music {
                    Button { media.toggleFavorite() } label: {
                        Image(systemName: media.favorite ? "star.fill" : "star").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(media.favorite ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.8)))
                            .contentTransition(.symbolEffect(.replace)).frame(width: 30, height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(L("المفضلة", "Favorite")).accessibilityLabel(L("المفضلة", "Favorite"))
                }
            }
            Scrubber()
            HStack(spacing: 26) {
                control("backward.fill", 14, L("السابق", "Previous")) { media.previous() }
                control(media.playing ? "pause.fill" : "play.fill", 20, L("تشغيل أو إيقاف", "Play or pause")) { media.playPause() }
                control("forward.fill", 14, L("التالي", "Next")) { media.next() }
            }
        }
        .padding(11)
    }
    private func control(_ icon: String, _ size: CGFloat, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: size)).contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

struct Scrubber: View {
    @ObservedObject var media = MediaService.shared
    @State private var drag: Double?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let total = max(media.track?.duration ?? 1, 1)
            let pos = drag.map { $0 * total } ?? media.position(at: ctx.date)
            HStack(spacing: 8) {
                Text(clock(pos)).frame(width: total >= 3600 ? 46 : 34, alignment: .leading)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(Look.accent).frame(width: g.size.width * (media.track?.isLive == true ? 1 : min(pos / total, 1)))
                    }
                    .frame(height: drag == nil ? 4 : 7).frame(maxHeight: .infinity).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(max($0.location.x / g.size.width, 0), 1) }
                        .onEnded { _ in if let d = drag { media.seek(to: d * total) }; drag = nil })
                }.frame(height: 12).allowsHitTesting(media.track?.isLive != true)
                Text(media.track?.isLive == true ? L("مباشر", "Live") : clock(total)).frame(width: total >= 3600 ? 46 : 34, alignment: .trailing)
            }
            .font(.system(size: 9, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
        }
    }
}

struct EmptyPlayer: View {
    @ObservedObject var media = MediaService.shared
    var body: some View {
        VStack(spacing: 10) {
            Text(media.accessDenied ? L("اسمح لـ Lamha بالتحكم في المشغّل من إعدادات الخصوصية ← الأتمتة", "Allow Lamha to control your player in Privacy settings → Automation") : L("ما في شي شغّال", "Nothing is playing"))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ForEach(Player.allCases, id: \.self) { p in
                    Button(p.rawValue) { media.openPlayer(p) }.buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.white.opacity(0.1), in: Capsule())
                }
            }
        }.padding(12)
    }
}

struct DayCard: View {
    @ObservedObject var model = NotchModel.shared
    @ObservedObject var cal = CalendarService.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Lang.locale)))
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Label("\(model.battery)%", systemImage: model.charging ? "bolt.fill" : "battery.75percent")
                    .labelStyle(.titleAndIcon).font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(model.charging ? .green : model.battery <= 20 ? Look.coral : Look.apricot).fixedSize()
            }
            if !cal.granted {
                Button(L("فعّل التقويم", "Turn on Calendar")) { cal.request() }.buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.1), in: Capsule())
            } else if cal.items.isEmpty {
                Text(L("ما عندك مواعيد قريبة", "No upcoming events")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            ForEach(cal.items) { e in
                HStack(spacing: 7) {
                    Capsule().fill(Color(nsColor: e.color)).frame(width: 3, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Text(when(e)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            Spacer(minLength: 0)
            ModeButtons()
        }.padding(11)
    }
    private func when(_ e: CalendarService.Item) -> String {
        let day = Calendar.current.isDateInTomorrow(e.start) ? L("بكرا ", "Tomorrow ") : ""
        return day + (e.allDay ? L("طول اليوم", "All day") : e.start.formatted(.dateTime.hour().minute().locale(Lang.locale)))
    }
}
