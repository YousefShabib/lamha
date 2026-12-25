import AppKit
import Combine
import SwiftUI

/// Time-synced lyrics from lrclib.net, a free public library. Only the title and artist are sent, and only for
/// Spotify and Apple Music: titles from a browser are never looked up.
@MainActor final class LyricsService: ObservableObject {
    static let shared = LyricsService()
    struct Line: Equatable { var time: Double, text: String }

    /// The line being sung now, or nil while there is nothing to show.
    @Published private(set) var line: String?
    private(set) var height: CGFloat = 0
    private var lines: [Line] = []
    private var key = ""
    private var retryAt = Date.distantPast
    private var cache: [String: [Line]] = [:]
    private var timer: Timer?
    private var resync: Timer?
    private var watch: AnyCancellable?
    private var fixed = false          // demo lines
    static let textWidth: CGFloat = 250
    static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.httpAdditionalHeaders = ["User-Agent": "NotchLyrics/1.0"]
        return URLSession(configuration: c)
    }()

    func start() {
        // objectWillChange fires before the values change, so look on the next turn of the run loop.
        watch = MediaService.shared.objectWillChange.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated { LyricsService.shared.update() }
        }
        update()
    }

    func update() {
        let media = MediaService.shared
        guard Prefs.on("showLyrics"), media.isActive, let t = media.track, t.player != .system, !t.isLive, !t.artist.isEmpty else {
            lines = []; key = ""
            return tick()
        }
        let k = "\(t.title)|\(t.artist)|\(Int(t.duration))"
        if !fixed, k != key || (cache[k] == nil && Date() > retryAt) {
            key = k
            lines = cache[k] ?? []
            if cache[k] == nil { retryAt = Date().addingTimeInterval(60); fetch(t, k) }
        }
        tick()
    }

    // MARK: Following the song
    private func tick() {
        timer?.invalidate(); timer = nil
        let media = MediaService.shared
        guard media.playing, !lines.isEmpty else { resync?.invalidate(); resync = nil; return set(nil) }
        if resync == nil, !fixed {      // a jump made inside the player itself is not always announced
            resync = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { _ in MainActor.assumeIsolated { MediaService.shared.refresh() } }
        }
        let pos = media.position() + 0.2 + UserDefaults.standard.double(forKey: "lyricsShift")          // slightly early, so the eye keeps up with the voice
        let next = lines.firstIndex { $0.time > pos } ?? lines.count
        let text = next > 0 ? lines[next - 1].text : ""
        set(text.isEmpty ? nil : text)
        guard next < lines.count else { return }
        let t = Timer(timeInterval: max(lines[next].time - pos, 0.02), repeats: false) { _ in MainActor.assumeIsolated { LyricsService.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func set(_ new: String?) {
        guard new != line else { return }
        let wide = ((new ?? "") as NSString).size(withAttributes: [.font: Self.font]).width
        withAnimation(NotchModel.spring) {
            height = new == nil ? 0 : wide > Self.textWidth ? 42 : 26
            line = new
        }
    }

    // MARK: Fetching
    private struct Hit: Decodable { var duration: Double?; var syncedLyrics: String? }

    private func fetch(_ t: Track, _ k: String) {
        let title = Self.clean(t.title)
        Self.search([.init(name: "track_name", value: title), .init(name: "artist_name", value: t.artist)], t.duration) { [weak self] ok, found in
            if !found.isEmpty || !ok { self?.store(found, k, ok); return }
            Self.search([.init(name: "q", value: "\(title) \(t.artist)")], t.duration) { self?.store($1, k, $0) }
        }
    }
    private func store(_ found: [Line], _ k: String, _ ok: Bool) {
        guard ok else { return }                 // no connection: try again later
        if cache.count > 100 { cache.removeAll() }
        cache[k] = found
        guard k == key else { return }
        lines = found
        tick()
    }

    private static func search(_ q: [URLQueryItem], _ duration: Double, done: @escaping @MainActor (Bool, [Line]) -> Void) {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = q
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        session.dataTask(with: c.url!) { data, resp, _ in
            let hits = (resp as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap { try? JSONDecoder().decode([Hit].self, from: $0) } : nil
            // Another edit of the same song has other timings, so the length must match.
            func off(_ h: Hit) -> Double { abs((h.duration ?? 0) - duration) }
            let best = (hits ?? []).filter { $0.syncedLyrics?.isEmpty == false && off($0) <= 3 }.min { off($0) < off($1) }
            let lines = parse(best?.syncedLyrics ?? "")
            DispatchQueue.main.async { MainActor.assumeIsolated { done(hits != nil, lines) } }
        }.resume()
    }

    /// "Song (feat. X) - 2011 Remaster" is listed as "Song".
    nonisolated static func clean(_ s: String) -> String {
        var t = s
        for p in [#"\s*[\(\[](feat|ft|with)\b[^\)\]]*[\)\]]"#, #"\s+-\s+[^-]*(remaster|version|edit|mix)[^-]*$"#] {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? s : t
    }

    /// Lines look like "[01:23.45] text", sometimes with several times in front.
    nonisolated static func parse(_ lrc: String) -> [Line] {
        let stamp = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        var all: [Line] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let r = raw as NSString, m = stamp.matches(in: raw, range: NSRange(location: 0, length: r.length))
            guard let last = m.last else { continue }
            let text = r.substring(from: last.range.upperBound).trimmingCharacters(in: .whitespaces)
            for x in m { all.append(Line(time: (Double(r.substring(with: x.range(at: 1))) ?? 0) * 60 + (Double(r.substring(with: x.range(at: 2))) ?? 0), text: text)) }
        }
        all.sort { $0.time < $1.time }
        // Short pauses keep the last line up; only long ones close the strip.
        return all.enumerated().filter { i, l in !l.text.isEmpty || i + 1 == all.count || all[i + 1].time - l.time > 5 }.map(\.element)
    }

    // MARK: Checks
    func loadDemo(from start: Double) {
        fixed = true
        lines = Self.parse("""
        [00:00.00]
        [\(Self.stamp(start + 1))]\(L("سطر قصير للتجربة", "Words that follow the song"))
        [\(Self.stamp(start + 3))]\(L("وهاد سطر أطول بكثير من اللي قبله حتى نشوف كيف بينزل على سطرين", "And a much longer line than the one before it, to see how it wraps onto two"))
        [\(Self.stamp(start + 5))]A short test line
        [\(Self.stamp(start + 7))]
        [\(Self.stamp(start + 60))]end
        """)
        self.start()
    }
    private static func stamp(_ s: Double) -> String { String(format: "%02d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }
    /// Looks songs up and prints how many lines came back, without the words.
    func check(_ list: [(String, String, Double)]) {
        for (t, a, d) in list {
            let k = t
            fetch(Track(title: t, artist: a, duration: d, player: .spotify, appID: ""), k)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                let l = self.cache[k]
                print("\(t): \(l.map { "\($0.count) lines, \($0.first?.time ?? 0)s to \($0.last?.time ?? 0)s" } ?? "no answer")"); fflush(stdout)
            }
        }
    }
}

struct LyricLine: View {
    @ObservedObject var lyrics = LyricsService.shared
    var body: some View {
        ZStack {
            if let l = lyrics.line {
                Text(l).font(Font(LyricsService.font)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: LyricsService.textWidth, height: max(lyrics.height - 6, 0)).id(l)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity.combined(with: .offset(y: -6))))
            }
        }.frame(height: lyrics.height, alignment: .top)
    }
}
