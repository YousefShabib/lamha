import AppKit
import SwiftUI

/// Study sessions: focus rounds with short breaks, then a long break after the last round.
@MainActor final class StudyTimer: ObservableObject {
    static let shared = StudyTimer()
    static let rounds = 4

    enum Phase {
        case focus, short, long
        var title: String { self == .focus ? L("وقت التركيز", "Focus time") : self == .short ? L("استراحة قصيرة", "Short break") : L("استراحة طويلة", "Long break") }
        var icon: String { self == .focus ? "book.fill" : self == .short ? "cup.and.saucer.fill" : "figure.walk" }
        var colors: [Color] {
            self == .focus ? [Look.apricot, Look.coral] : [Color(red: 0.55, green: 0.90, blue: 0.75), Color(red: 0.30, green: 0.72, blue: 0.74)]
        }
        var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing) }
    }
    enum Plan: String, CaseIterable {
        case classic, deep
        var label: String { self == .classic ? "25 / 5" : "50 / 10" }
        func minutes(_ p: Phase) -> Double {
            switch (self, p) {
            case (.classic, .focus): return 25
            case (.classic, .short): return 5
            case (.classic, .long): return 15
            case (.deep, .focus): return 50
            case (.deep, .short): return 10
            case (.deep, .long): return 25
            }
        }
    }

    @Published private(set) var phase = Phase.focus
    @Published private(set) var done = 0               // finished focus rounds in this set
    @Published private(set) var end: Date?             // set while running
    @Published private(set) var pausedLeft: Double?    // set while paused
    @Published private(set) var plan = Plan(rawValue: UserDefaults.standard.string(forKey: "studyPlan") ?? "") ?? .classic
    @Published private(set) var today = (sessions: 0, minutes: 0)
    private var fire: Timer?
    /// LAMHA_FAST=500 runs a whole set in seconds for testing, without touching the saved totals.
    private let speed = Double(ProcessInfo.processInfo.environment["LAMHA_FAST"] ?? "") ?? 1

    var running: Bool { end != nil }
    var active: Bool { end != nil || pausedLeft != nil }
    var total: Double { plan.minutes(phase) * 60 / speed }
    func left(at d: Date = Date()) -> Double { max(end?.timeIntervalSince(d) ?? pausedLeft ?? total, 0) }

    func toggle() {
        if running { let l = left(); halt(); withAnimation(NotchModel.spring) { pausedLeft = l } }
        else { run(pausedLeft ?? total) }
    }
    func pause() { if running { toggle() } }
    func reset() { halt(); withAnimation(NotchModel.spring) { pausedLeft = nil; phase = .focus; done = 0 } }
    func choose(_ p: Plan) {
        guard !active else { return }
        withAnimation(NotchModel.spring) { plan = p; phase = .focus; done = 0 }
        UserDefaults.standard.set(p.rawValue, forKey: "studyPlan")
    }
    /// Moves on without counting an unfinished focus round.
    func skip() { advance(counted: false) }

    private func run(_ seconds: Double) {
        withAnimation(NotchModel.spring) { pausedLeft = nil; end = Date().addingTimeInterval(seconds) }
        schedule()
    }
    private func schedule() {
        fire?.invalidate(); fire = nil
        guard let end else { return }
        let t = Timer(fire: end, interval: 0, repeats: false) { _ in MainActor.assumeIsolated { StudyTimer.shared.finished() } }
        RunLoop.main.add(t, forMode: .common)
        fire = t
    }
    private func halt() { fire?.invalidate(); fire = nil; end = nil }

    private func finished() {
        let ended = phase
        if ended == .focus { record() }
        advance(counted: ended == .focus)
        if Prefs.on("studySound") { NSSound(named: ended == .focus ? "Glass" : "Hero")?.play() }
        NotchModel.shared.show(active ? .study(phase) : .studyDone, for: 5)
    }

    private func advance(counted: Bool) {
        let ended = phase
        // One change for phase and clock together, so the panel never shows a stopped moment in between.
        withAnimation(NotchModel.spring) {
            pausedLeft = nil
            if counted { done += 1 }
            switch ended {
            case .focus: phase = done >= Self.rounds ? .long : .short
            case .short: phase = .focus
            case .long: phase = .focus; done = 0
            }
            end = ended == .long ? nil : Date().addingTimeInterval(total)   // a finished set waits for you
        }
        schedule()
    }

    // MARK: Today's totals
    private static var day: String { Date().formatted(.iso8601.year().month().day()) }
    func loadToday() {
        let d = UserDefaults.standard
        let same = d.string(forKey: "studyDay") == Self.day
        today = same ? (d.integer(forKey: "studySessions"), d.integer(forKey: "studyMinutes")) : (0, 0)
    }
    func clearToday() {
        today = (0, 0)
        for k in ["studyDay", "studySessions", "studyMinutes"] { UserDefaults.standard.removeObject(forKey: k) }
    }
    private func record() {
        if speed == 1 { loadToday() }          // starts from zero after midnight
        today = (today.sessions + 1, today.minutes + Int(plan.minutes(.focus)))
        guard speed == 1 else { return }
        let d = UserDefaults.standard
        d.set(Self.day, forKey: "studyDay"); d.set(today.sessions, forKey: "studySessions"); d.set(today.minutes, forKey: "studyMinutes")
    }
}

struct StudyCard: View {
    @ObservedObject var study = StudyTimer.shared
    var body: some View {
        HStack(spacing: 20) {
            ring
            VStack(alignment: Lang.edge, spacing: 11) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(study.phase.title, systemImage: study.phase.icon).font(.system(size: 14, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }.environment(\.layoutDirection, Lang.direction)
                dots
                buttons
            }.frame(maxWidth: .infinity, alignment: Lang.side)
            Rectangle().fill(.white.opacity(0.08)).frame(width: 1).padding(.vertical, 18)
            side.frame(width: 112)
        }
        .padding(.horizontal, 20)
        .onAppear { study.loadToday() }
    }

    private var ring: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = study.left(at: ctx.date)
            ZStack {
                Circle().stroke(.white.opacity(0.10), lineWidth: 8)
                Circle().trim(from: 0, to: min(left / study.total, 1))
                    .stroke(study.phase.gradient, style: .init(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(clock(left.rounded(.up))).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white.opacity(study.pausedLeft == nil ? 1 : 0.5))
            }.frame(width: 114, height: 114)
        }
    }

    private var subtitle: String {
        if study.pausedLeft != nil { return L("متوقف مؤقتاً", "Paused") }
        if study.phase == .focus { return L("الجولة \(study.done + 1) من \(StudyTimer.rounds)", "Round \(study.done + 1) of \(StudyTimer.rounds)") }
        return study.phase == .long ? L("خلصت كل الجولات", "All rounds done") : L("بعدها الجولة \(min(study.done + 1, StudyTimer.rounds))", "Next: round \(min(study.done + 1, StudyTimer.rounds))")
    }

    /// One capsule per round, filled in reading order.
    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(0..<StudyTimer.rounds, id: \.self) { i in
                let current = i == study.done && study.phase == .focus && study.active
                Capsule().fill(i < study.done ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(current ? 0.4 : 0.14)))
                    .frame(width: current ? 26 : 16, height: 5)
            }
        }.environment(\.layoutDirection, Lang.direction)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if study.active || study.done > 0 { round("arrow.counterclockwise", L("من الأول", "Start over")) { study.reset() } }
            if study.active { round("forward.end.fill", L("تخطّى", "Skip")) { study.skip() } }
            Button { study.toggle() } label: {
                Label(study.running ? L("وقّف", "Pause") : study.active ? L("كمّل", "Resume") : L("ابدأ", "Start"), systemImage: study.running ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.black).frame(width: 84, height: 31)
                    .background(study.phase.gradient, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain)
        }
    }
    private func round(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 31, height: 31)
                .background(.white.opacity(0.1), in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }

    private var side: some View {
        VStack(alignment: Lang.edge, spacing: 10) {
            VStack(alignment: Lang.edge, spacing: 1) {
                Text(L("اليوم", "Today")).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                Text(spent).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                Text(L("الجلسات: \(study.today.sessions)", "Sessions: \(study.today.sessions)")).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 5) {
                ForEach(StudyTimer.Plan.allCases, id: \.self) { p in
                    Button { study.choose(p) } label: {
                        Text(p.label).font(.system(size: 10, weight: .semibold, design: .rounded)).frame(width: 53, height: 23)
                            .background(.white.opacity(study.plan == p ? 0.18 : 0.06), in: Capsule())
                            .foregroundStyle(study.plan == p ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(0.6))).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(study.active).help(L("تركيز / استراحة بالدقايق", "Focus / break, in minutes"))
                }
            }.opacity(study.active ? 0.45 : 1)
        }.frame(maxWidth: .infinity, alignment: Lang.side)
    }
    private var spent: String { String(format: "%d:%02d", study.today.minutes / 60, study.today.minutes % 60) }
}
