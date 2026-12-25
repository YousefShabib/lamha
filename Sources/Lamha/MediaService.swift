import AppKit
import SwiftUI

struct Track: Equatable {
    var title: String, artist: String
    var duration: Double          // seconds
    var player: Player
    var appID: String
    var isLive: Bool { duration <= 0 }   // streams have no length
}

enum Player: String, CaseIterable {
    case spotify = "Spotify", music = "Music"
    case system = "System"        // anything else macOS reports, such as a browser
    /// The players we can script directly.
    static let allCases: [Player] = [.spotify, .music]
    var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    var notification: String { self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo" }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

/// Now-playing info and control for Spotify and Apple Music, through their public scripting interfaces.
@MainActor final class MediaService: ObservableObject {
    static let shared = MediaService()

    @Published var track: Track?
    @Published var playing = false
    @Published var artwork: NSImage?
    @Published var accessDenied = false
    @Published var favorite = false       // Apple Music only
    private var anchor = (position: 0.0, date: Date())
    private var artKey = ""
    private var fixed = false             // demo track
    private var skipped: (from: String, forward: Bool, date: Date)?

    /// Stays visible while paused, with the waves at rest.
    var isActive: Bool { track != nil && Prefs.on("showMedia") }

    func position(at date: Date = Date()) -> Double {
        let p = anchor.position + (playing ? date.timeIntervalSince(anchor.date) : 0)
        guard let track, !track.isLive else { return max(p, 0) }
        return min(max(p, 0), track.duration)
    }

    func start() {
        for p in Player.allCases {
            DistributedNotificationCenter.default().addObserver(forName: .init(p.notification), object: nil, queue: .main) { [weak self] n in
                let state = n.userInfo?["Player State"] as? String
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if state == "Stopped" { self.clear(p) } else { self.refresh(p, takeOver: state == "Playing") }
                }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let p = Player.allCases.first(where: { $0.bundleID == id }) { self?.clear(p) }
            }
        }
        refresh()
        SystemMedia.shared.onChange = { [weak self] in self?.apply($0) }
        SystemMedia.shared.sync()
    }

    /// Spotify and Music are read directly (with artwork), so only other apps are taken from the system.
    private func apply(_ i: SystemMedia.Info) {
        guard Prefs.enabled else { return }
        guard let app = i.app, let title = i.title, !title.isEmpty,
              !Player.allCases.contains(where: { $0.bundleID == app }) else {
            if track?.player == .system { clear(.system); refresh() }
            return
        }
        if track?.player != .system, track != nil, !i.playing { return }
        let new = Track(title: title, artist: i.artist ?? "", duration: i.duration ?? 0, player: .system, appID: app)
        let since = i.playing ? Date().timeIntervalSince1970 - (i.stamp ?? Date().timeIntervalSince1970) : 0
        anchor = ((i.elapsed ?? 0) + max(since, 0), Date())
        withAnimation(NotchModel.spring) { track = new; playing = i.playing }
        artKey = "system|\(app)"
        announceSkip(title)
        artwork = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    func refresh() {
        guard !fixed else { return }
        if track?.player == .system { return }   // the watcher keeps it current
        if let p = track?.player { refresh(p, takeOver: true) }
        else { Player.allCases.forEach { refresh($0, takeOver: false) } }
    }

    func dropSystem() { if track?.player == .system { clear(.system); refresh() } }

    func stop() {
        SystemMedia.shared.stop()
        if let p = track?.player { clear(p) }
        skipped = nil
    }
    func resume() { SystemMedia.shared.sync(); refresh() }

    private func clear(_ p: Player) {
        guard track?.player == p else { return }
        withAnimation(NotchModel.spring) { track = nil; playing = false; artwork = nil }
        artKey = ""
    }

    private func refresh(_ p: Player, takeOver: Bool) {
        guard Prefs.enabled else { return }
        guard p.isRunning else { return clear(p) }   // never launch a player just by asking it
        let script = """
        tell application "\(p.rawValue)"
          if player state is stopped then return "stopped"
          set t to current track
          return (player state as text) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (((duration of t) * 1000) div 1) & linefeed & ((player position * 1000) div 1)\(p == .music ? " & linefeed & (favorited of t)" : "")
        end tell
        """
        Self.run(script) { [weak self] out, err in
            guard let self, Prefs.enabled else { return }
            if err.contains("-1743") { self.accessDenied = true; return }
            let f = out.components(separatedBy: "\n")
            guard f.count >= 5 else { if out == "stopped" { self.clear(p) }; return }
            self.accessDenied = false
            let isPlaying = f[0] == "playing"
            // A paused player must not replace the one that is playing.
            if let cur = self.track, cur.player != p, !isPlaying || !takeOver && self.playing { return }
            // AppleScript may print big numbers as 2.1E+5; Spotify reports ms, Music seconds.
            let raw = (Double(f[3].replacingOccurrences(of: ",", with: ".")) ?? 0) / 1000
            let new = Track(title: f[1], artist: f[2], duration: p == .spotify ? raw / 1000 : raw, player: p, appID: p.bundleID)
            self.anchor = ((Double(f[4].replacingOccurrences(of: ",", with: ".")) ?? 0) / 1000, Date())
            withAnimation(NotchModel.spring) { self.track = new; self.playing = isPlaying }
            self.favorite = p == .music && f.count > 5 && f[5] == "true"
            self.loadArt(new)
            self.announceSkip(new.title)
        }
    }

    private func loadArt(_ t: Track) {
        let key = "\(t.player)|\(t.title)|\(t.artist)"
        guard key != artKey else { return }
        artKey = key
        let set: (Data?) -> Void = { [weak self] data in
            guard let self, self.artKey == key else { return }
            withAnimation(.easeInOut(duration: 0.25)) { self.artwork = data.flatMap(NSImage.init(data:)) }
        }
        if t.player == .spotify {
            Self.run("tell application \"Spotify\" to return artwork url of current track") { out, _ in
                guard let url = URL(string: out), url.scheme == "https" else { return set(nil) }
                URLSession.shared.dataTask(with: url) { d, _, _ in DispatchQueue.main.async { set(d) } }.resume()
            }
        } else {
            Self.run("tell application \"Music\" to return raw data of artwork 1 of current track") { out, _ in
                // Printed as «data XXXX<hex>»
                guard let r = out.range(of: "«data ") else { return set(nil) }
                let hex = Array(out[r.upperBound...].dropFirst(4).utf8.prefix { $0 < 128 })
                var data = Data(capacity: hex.count / 2)
                func v(_ c: UInt8) -> UInt8 { c <= 57 ? c &- 48 : (c | 32) &- 87 }
                for i in stride(from: 0, to: hex.count - 1, by: 2) { data.append(v(hex[i]) << 4 | v(hex[i + 1])) }
                set(data)
            }
        }
    }

    // MARK: Control
    func playPause() { withAnimation(NotchModel.spring) { anchor = (position(), Date()); playing.toggle() }; command("playpause", .toggle) }
    /// A swipe on the closed notch: change track, then show the new title once it is known.
    func skip(forward: Bool) {
        guard let track else { return }
        skipped = (track.title, forward, Date())
        forward ? next() : previous()
    }
    private func announceSkip(_ title: String) {
        guard let s = skipped, s.from != title else { return }
        skipped = nil
        if Date().timeIntervalSince(s.date) < 4 { NotchModel.shared.show(.track(title, forward: s.forward), for: 1.8) }
    }
    func next() { command("next track", .next) }
    func previous() { command("previous track", .previous) }
    /// Apple Music only: Spotify offers no way to like a song or to ask whether it is liked.
    func toggleFavorite() {
        guard track?.player == .music else { return }
        let want = !favorite
        Self.run("tell application \"Music\" to set favorited of current track to \(want)") { [weak self] _, err in
            guard err.isEmpty else { return }
            self?.favorite = want
            NotchModel.shared.tapHaptic()
        }
    }
    func seek(to seconds: Double) {
        objectWillChange.send()
        anchor = (seconds, Date())
        if track?.player == .system { SystemMedia.shared.seek(to: seconds) }
        else { command("set player position to \(Int(seconds))") }
    }
    func openPlayer(_ p: Player? = nil) {
        guard let id = p?.bundleID ?? track?.appID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
    private func command(_ c: String, _ system: SystemMedia.Command? = nil) {
        if track?.player == .system { if let system { SystemMedia.shared.send(system) }; return }
        guard let p = track?.player, p.isRunning else { return }
        Self.run("tell application \"\(p.rawValue)\" to \(c)") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refresh(p, takeOver: true) }
        }
    }

    private static let queue = DispatchQueue(label: "lamha.scripts")
    private static func run(_ script: String, done: @escaping @MainActor (String, String) -> Void) {
        queue.async {
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = out; p.standardError = err
            var o = "", e = ""
            do {
                try p.run()
                o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
            } catch { e = error.localizedDescription }
            let text = o.trimmingCharacters(in: .newlines)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(text, e) } }
        }
    }

    func loadDemo() {
        fixed = true
        track = Track(title: "Demo Track", artist: "Lamha", duration: 214, player: .spotify, appID: Player.spotify.bundleID)
        playing = true
        anchor = (81, Date())
    }
}
