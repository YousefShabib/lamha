import AppKit
import SwiftUI

/// The last few things copied, newest first. Kept in memory only: nothing is written to disk.
@MainActor final class ClipboardService: ObservableObject {
    static let shared = ClipboardService()
    static let limit = 4

    struct Item: Identifiable {
        enum Kind { case text, link, image, files }
        let id = UUID()
        var parts: [[NSPasteboard.PasteboardType: Data]]     // enough to paste it back with its formatting
        var kind: Kind
        var label: String
        var thumb: NSImage?
        var same: String                                     // equal for two copies of the same thing
    }
    @Published private(set) var items: [Item] = []
    @Published private(set) var copied: UUID?                // shows a tick for a moment
    private var board = NSPasteboard.general
    private var seen = 0
    private var timer: Timer?

    private static let kept: [NSPasteboard.PasteboardType] = [.string, .rtf, .html, .png, .tiff, .fileURL, .URL]
    /// Password managers mark what must not be remembered.
    private static let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]
    private static let maxBytes = 40_000_000

    func start() {
        timer?.invalidate()
        seen = board.changeCount
        // macOS sends no notification for a copy; comparing one number twice a second costs next to nothing.
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { ClipboardService.shared.look() } }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil; clear() }
    func clear() { withAnimation(NotchModel.spring) { items = [] } }

    private func look() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        guard Prefs.on("tabClips") else { return }
        guard let new = read() else { return }
        withAnimation(NotchModel.spring) {
            items.removeAll { $0.same == new.same }
            items.insert(new, at: 0)
            items = Array(items.prefix(Self.limit))
        }
    }

    private func read() -> Item? {
        let types = board.types?.map(\.rawValue) ?? []
        guard !types.isEmpty, !Self.secret.contains(where: types.contains) else { return nil }
        var size = 0
        var parts: [[NSPasteboard.PasteboardType: Data]] = []
        for i in board.pasteboardItems ?? [] {
            var p: [NSPasteboard.PasteboardType: Data] = [:]
            for t in Self.kept where i.types.contains(t) {
                if t == .tiff, p[.png] != nil { continue }   // the same picture twice
                if let d = i.data(forType: t) { p[t] = d; size += d.count }
            }
            if !p.isEmpty { parts.append(p) }
        }
        guard let first = parts.first, size <= Self.maxBytes else { return nil }

        let urls = parts.compactMap { $0[.fileURL].flatMap { URL(dataRepresentation: $0, relativeTo: nil) } }
        if let f = urls.first {
            return Item(parts: parts, kind: .files, label: urls.count > 1 ? L("\(f.lastPathComponent) و\(urls.count - 1) كمان", "\(f.lastPathComponent) and \(urls.count - 1) more") : f.lastPathComponent,
                        thumb: NSWorkspace.shared.icon(forFile: f.path), same: "f" + urls.map(\.path).joined(separator: "\n"))
        }
        let text = parts.compactMap { $0[.string].map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n")
        let flat = text.split(whereSeparator: \.isWhitespace).prefix(60).joined(separator: " ")
        if !flat.isEmpty {
            let link = !flat.contains(" ") && (flat.hasPrefix("https://") || flat.hasPrefix("http://"))
            return Item(parts: parts, kind: link ? .link : .text, label: String(flat.prefix(200)), same: "t" + text)
        }
        guard let d = first[.png] ?? first[.tiff], let img = NSImage(data: d) else { return nil }
        let px = img.representations.first
        return Item(parts: parts, kind: .image, label: L("صورة \u{2066}\(px?.pixelsWide ?? 0) × \(px?.pixelsHigh ?? 0)\u{2069}", "Image \(px?.pixelsWide ?? 0) × \(px?.pixelsHigh ?? 0)"), thumb: Self.small(img),
                    same: "i\(d.count).\(d.hashValue)")
    }
    private static func small(_ img: NSImage) -> NSImage {
        let k = 72 / max(img.size.width, img.size.height, 1), s = NSSize(width: max(img.size.width * k, 1), height: max(img.size.height * k, 1))
        let t = NSImage(size: s)
        t.lockFocus(); img.draw(in: NSRect(origin: .zero, size: s)); t.unlockFocus()
        return t
    }

    /// Puts an item back on the clipboard, ready to paste, and moves it to the first row.
    func copy(_ item: Item) {
        board.clearContents()
        board.writeObjects(item.parts.map { p in
            let i = NSPasteboardItem()
            for (t, d) in p { i.setData(d, forType: t) }
            return i
        })
        seen = board.changeCount
        NotchModel.shared.tapHaptic()
        withAnimation(NotchModel.spring) {
            copied = item.id
            if let k = items.firstIndex(where: { $0.id == item.id }) { items.insert(items.remove(at: k), at: 0) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copied == item.id { withAnimation(NotchModel.spring) { self?.copied = nil } }
        }
    }
    func remove(_ item: Item) { withAnimation(NotchModel.spring) { items.removeAll { $0.id == item.id } } }

    // MARK: Checks, on a private pasteboard so the real clipboard is never touched
    func check() {
        board = NSPasteboard(name: .init("local.lamha.test"))
        func put(_ s: String, _ extra: String? = nil) {
            board.clearContents(); board.setString(s, forType: .string)
            if let extra { board.setString("", forType: .init(extra)) }
            look()
        }
        func say(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", what) }
        seen = board.changeCount
        ["one", "two", "three", "four", "five"].forEach { put($0) }
        say("keeps the last 4, newest first", items.map(\.label) == ["five", "four", "three", "two"])
        put("three"); say("copying again moves it up, no duplicate", items.map(\.label) == ["three", "five", "four", "two"])
        put("secret", Self.secret[0]); say("concealed text is skipped", !items.contains { $0.label == "secret" })
        copy(items[3]); say("copy puts it on the clipboard", board.string(forType: .string) == "two" && items[0].label == "two")
        look(); say("its own copy is not added twice", items.count == 4)
        remove(items[1]); say("delete removes only that row", items.map(\.label) == ["two", "five", "four"])
        items = []
        board.clearContents(); board.writeObjects([URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app") as NSURL]); look()
        copy(items[0]); say("file goes back as a file", (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.lastPathComponent == "Finder.app")
        let bold = NSAttributedString(string: L("خلصت المحاضرة، بشوفك الساعة 5\nعند باب المكتبة", "Lecture is over, see you at 5\nby the library door"), attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        board.clearContents(); board.writeObjects([bold]); look()
        copy(items[0]); say("formatting is kept", board.data(forType: .rtf) != nil)
        put("https://example.com/some/long/address")
        board.clearContents(); board.writeObjects([NSWorkspace.shared.icon(forFile: "/Applications")]); look()
        copy(items[0]); say("picture goes back as a picture", items[0].kind == .image && NSImage(pasteboard: board) != nil)
        copied = items[0].id
        fflush(stdout)
    }
}

struct ClipboardCard: View {
    @ObservedObject var clip = ClipboardService.shared
    var body: some View {
        ZStack {
            if clip.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 24)).foregroundStyle(Look.accent)
                    Text(L("اللي بتنسخه بيظهر هون", "What you copy shows up here")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 5) { ForEach(clip.items) { row($0) } }.frame(maxHeight: .infinity, alignment: .top)
            }
        }.environment(\.layoutDirection, Lang.direction)
    }

    private func row(_ i: ClipboardService.Item) -> some View {
        let done = clip.copied == i.id
        return HStack(spacing: 9) {
            Group {
                if let t = i.thumb { Image(nsImage: t).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4)) }
                else { Image(systemName: i.kind == .link ? "link" : Lang.english ? "text.alignleft" : "text.alignright").font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.accent) }
            }.frame(width: 24, height: 24)
            Text(i.label).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            button(done ? "checkmark" : "doc.on.doc", L("انسخ", "Copy"), done ? AnyShapeStyle(.green) : AnyShapeStyle(Look.accent)) { clip.copy(i) }
            button("trash", L("احذف", "Delete"), AnyShapeStyle(.white.opacity(0.55))) { clip.remove(i) }
        }
        .padding(.horizontal, 9).frame(height: 34)
        .background(Look.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
    private func button(_ icon: String, _ name: String, _ tint: AnyShapeStyle, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace)).frame(width: 34, height: 26)
                .background(.white.opacity(0.08), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
