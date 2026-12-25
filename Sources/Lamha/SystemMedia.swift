import AppKit

/// What macOS itself lists as "now playing" (browsers, video players, any app).
/// Uses the private MediaRemote framework from inside osascript, which macOS still lets read it.
/// If Apple closes this, only this source stops; Spotify and Music keep working.
@MainActor final class SystemMedia {
    static let shared = SystemMedia()

    struct Info: Decodable, Equatable {
        var app: String?, title: String?, artist: String?
        var duration: Double?, elapsed: Double?, stamp: Double?
        var playing: Bool
    }
    var onChange: ((Info) -> Void)?
    private var process: Process?
    private var buffer = Data()
    private var fastFailures = 0

    private static let load = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    """
    /// Prints one JSON line per change. Ends with its parent, and restarts every half hour to stay small.
    private static let watcher = load + """
    ObjC.bindFunction('getppid', ['int', []]);
    const R = $.NSClassFromString('MRNowPlayingRequest'), P = 'kMRMediaRemoteNowPlayingInfo';
    const out = $.NSFileHandle.fileHandleWithStandardOutput, parent = $.getppid();
    const str = f => { try { const v = ObjC.unwrap(f()); return typeof v === 'string' ? v : null } catch (e) { return null } };
    let last = '';
    for (let n = 0; n < 1800 && $.getppid() === parent; n++) {
      const o = { playing: false };
      try {
        const c = R.localNowPlayingPlayerPath.client;
        o.app = str(() => c.parentApplicationBundleIdentifier) || str(() => c.bundleIdentifier);
        const i = R.localNowPlayingItem.nowPlayingInfo;
        const num = k => { try { const v = Number(ObjC.unwrap(i.objectForKey(P + k))); return isFinite(v) ? v : null } catch (e) { return null } };
        o.title = str(() => i.objectForKey(P + 'Title'));
        o.artist = str(() => i.objectForKey(P + 'Artist'));
        o.duration = num('Duration'); o.elapsed = num('ElapsedTime');
        try { const t = Number(i.objectForKey(P + 'Timestamp').timeIntervalSince1970); o.stamp = isFinite(t) ? t : null } catch (e) {}
        o.playing = !!R.localIsPlaying;
      } catch (e) {}
      const line = JSON.stringify(o);
      if (line !== last) { last = line; out.writeData($(line + '\\n').dataUsingEncoding(4)); }
      delay(1);
    }
    """

    func sync() { Prefs.on("showSystemMedia") ? start() : stop() }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    private func start() {
        guard process == nil else { return }
        let p = Process(), pipe = Pipe(), began = Date()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", Self.watcher]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemMedia.shared.receive(d, from: p) } }
        }
        p.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemMedia.shared.ended(p, after: Date().timeIntervalSince(began)) } }
        }
        do { try p.run(); process = p } catch { return }
    }

    private func ended(_ p: Process, after seconds: Double) {
        guard process === p else { return }
        process = nil
        fastFailures = seconds < 10 ? fastFailures + 1 : 0
        guard fastFailures < 5 else { return onChange?(Info(playing: false)) ?? () }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { SystemMedia.shared.sync() } }
    }

    private func receive(_ d: Data, from p: Process) {
        guard process === p else { return }
        buffer.append(d)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            if let info = try? JSONDecoder().decode(Info.self, from: line) { onChange?(info) }
        }
    }

    // MARK: Control
    enum Command: Int { case toggle = 2, next = 4, previous = 5 }
    func send(_ c: Command) {
        once("ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]); $.MRMediaRemoteSendCommand(\(c.rawValue), $()); delay(0.2)")
    }
    func seek(to s: Double) {
        once("ObjC.bindFunction('MRMediaRemoteSetElapsedTime', ['void', ['double']]); $.MRMediaRemoteSetElapsedTime(\(s)); delay(0.2)")
    }
    private func once(_ js: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", Self.load + js]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}
