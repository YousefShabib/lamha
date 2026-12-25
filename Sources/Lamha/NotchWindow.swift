import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Allow the panel to sit over the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

extension NSScreen {
    static var withNotch: NSScreen? { screens.first { $0.safeAreaInsets.top > 0 } ?? main }
}

final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class NotchWindowController {
    private let model = NotchModel.shared
    private let media = MediaService.shared
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var hoverWork: DispatchWorkItem?
    private var leaveTimer: Timer?
    private var activeTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var swipe = CGSize.zero
    private var swipeUsed = false
    private var dragCount = NSPasteboard(name: .drag).changeCount
    var pinned = false   // demo mode keeps the state fixed

    init() {
        panel = NotchPanel(contentRect: CGRect(origin: .zero, size: NotchModel.canvas),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        let host = ClickThroughHost(rootView: NotchView())
        host.sizingOptions = []
        panel.contentView = host
        place()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }) { monitors.append(m) }
        // The mirror waits for a click in another app. Lamha's own windows, like the large photo, do not close it.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.pinned, self.model.mirrorOpen, !self.isInside() { self.model.setExpanded(false) } }
        }) { monitors.append(m) }
        // A swipe that starts right as the pointer arrives still goes to the app underneath, so listen there too.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, !self.pinned, self.isInside() else { return }
                self.track()
                self.scroll(e)
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moves.union([.scrollWheel, .leftMouseDown]), handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                if e.window !== self.panel {
                    // While the control window is active, moves and swipes at the notch may arrive through it.
                    guard !self.pinned, e.type != .leftMouseDown else { return }
                    self.track()
                    if e.type == .scrollWheel, self.isInside() { self.scroll(e) }
                    return
                }
                switch e.type {
                case .scrollWheel: self.scroll(e)
                case .leftMouseDown: if !self.model.expanded { self.model.setExpanded(true) }
                default: self.track()
                }
            }
            return e
        }) { monitors.append(m) }

        // Global monitors say nothing while Lamha itself is the active app, and moves over the menu bar reach
        // no window of ours. So look at the pointer directly for as long as that lasts.
        let c = NotificationCenter.default
        observers = [
            c.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPointer(true) }
            },
            c.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPointer(false) }
            },
        ]
        if NSApp.isActive { followPointer(true) }
    }

    private func followPointer(_ on: Bool) {
        activeTimer?.invalidate(); activeTimer = nil
        guard on else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.track() } }
        RunLoop.main.add(t, forMode: .common)
        activeTimer = t
    }

    /// Takes the notch off the screen and stops listening to the pointer.
    func stop() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        followPointer(false)
        leaveTimer?.invalidate(); leaveTimer = nil
        hoverWork?.cancel()
        model.setExpanded(false)
        model.hovering = false; model.hud = nil; model.swipe = 0
        panel.orderOut(nil)
    }

    private func place() {
        guard let screen = NSScreen.withNotch else { return }
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            model.notch = CGSize(width: r.minX - l.maxX, height: screen.safeAreaInsets.top)
        } else {
            model.notch = CGSize(width: 185, height: 30)
        }
        let c = NotchModel.canvas
        panel.setFrame(CGRect(x: screen.frame.midX - c.width / 2, y: screen.frame.maxY - c.height,
                              width: c.width, height: c.height), display: true)
    }

    private func isInside() -> Bool {
        let s = model.bodySize(mediaActive: media.isActive), f = panel.frame, shift = model.bodyShift(mediaActive: media.isActive)
        // One extra point on top: the pointer can rest on the very edge of the screen.
        return CGRect(x: f.midX + shift - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height + 1)
            .contains(NSEvent.mouseLocation)
    }

    private func track() {
        guard !pinned else { return }
        guard NSEvent.pressedMouseButtons == 0 else { return openShelfForDrag() }
        dragCount = NSPasteboard(name: .drag).changeCount
        let inside = isInside()
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        guard inside != model.hovering else { return }
        withAnimation(NotchModel.spring) { model.hovering = inside }
        hoverWork?.cancel()
        if inside {
            watchLeave()
            scheduleOpen()
        } else {
            leaveTimer?.invalidate(); leaveTimer = nil
            later(0.22) { if !$0.model.mirrorOpen { $0.model.setExpanded(false) } }
        }
    }

    /// The pointer can leave without a final move event, so re-check while hovering.
    private func watchLeave() {
        leaveTimer?.invalidate()
        leaveTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
    }

    /// Dragging files up to the notch opens the shelf.
    private func openShelfForDrag() {
        let board = NSPasteboard(name: .drag), p = NSEvent.mouseLocation, f = panel.frame
        guard Prefs.on("tabShelf"), !model.expanded, board.changeCount != dragCount, board.types?.contains(.fileURL) == true,
              abs(p.x - f.midX) < 170, p.y > f.maxY - 60 else { return }
        panel.ignoresMouseEvents = false
        model.page = .shelf
        model.hovering = true
        model.setExpanded(true)
        watchLeave()
    }

    private func later(_ delay: Double, _ body: @escaping (NotchWindowController) -> Void) {
        let work = DispatchWorkItem { [weak self] in if let self { body(self) } }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Two-finger swipes: down opens, up closes, right is next and left is previous, without opening.
    private func scroll(_ e: NSEvent) {
        guard e.hasPreciseScrollingDeltas, e.momentumPhase.isEmpty else { return }
        if e.phase == .began || e.phase == .mayBegin {
            swipe = .zero; swipeUsed = false
            if !model.expanded { hoverWork?.cancel() }     // fingers down: wait for the swipe instead of opening
        }
        if e.phase == .ended || e.phase == .cancelled {
            if !swipeUsed {
                withAnimation(NotchModel.spring) { model.swipe = 0 }
                if model.hovering, !model.expanded { scheduleOpen() }
            }
            return
        }
        // Follow the fingers whatever the scroll direction setting is.
        let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        swipe.width += e.scrollingDeltaX * sign
        swipe.height += e.scrollingDeltaY * sign
        guard !swipeUsed else { return }
        let sideways = abs(swipe.width) > abs(swipe.height) * 1.3
        if sideways, media.track != nil, Prefs.on("swipeTracks") {
            let limit: CGFloat = 42
            if !model.expanded {
                withAnimation(.interactiveSpring) { model.swipe = max(-1, min(1, swipe.width / limit)) * NotchModel.maxSwipe }
            }
            if abs(swipe.width) >= limit { changeTrack(forward: swipe.width > 0) }
        } else if !sideways, abs(swipe.height) > 28 {
            swipeUsed = true
            hoverWork?.cancel()
            withAnimation(NotchModel.spring) { model.swipe = 0 }
            model.setExpanded(swipe.height > 0)
        }
    }

    private func changeTrack(forward: Bool) {
        swipeUsed = true
        model.tapHaptic(2)
        media.skip(forward: forward)
        // Hold the stretch for a moment, then let it wobble back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [model] in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.38)) { model.swipe = 0 }
        }
    }

    private func scheduleOpen() {
        // Long enough to start a swipe before the panel opens.
        if Prefs.on("openOnHover") { later(0.45) { $0.model.setExpanded(true) } }
    }
}
