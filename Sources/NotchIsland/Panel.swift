import AppKit
import Carbon
import SwiftUI

/// Rahmenloses Fenster über der Notch, auf allen Schreibtischen, ohne die aktive App zu wechseln.
final class NotchPanel: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Klicks sollen sofort wirken, auch wenn eine andere App vorne ist.
final class FirstClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchController {
    let m: IslandModel
    private(set) var panel: NotchPanel!
    private var screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]
    private var closeWork: DispatchWorkItem?
    private var monitors: [Any] = []
    private var swipe: (start: Int, acc: CGFloat, committed: Bool, hist: [(TimeInterval, CGFloat)])?
    private var lastWheelPage = Date.distantPast
    private var hotKey: HotKey?

    init(model: IslandModel) { m = model }

    static func notchScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func setup() {
        layout()
        let host = FirstClickHostingView(rootView: IslandRoot(m: m))
        host.frame = NSRect(origin: .zero, size: panel.frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.orderFrontRegardless()
        PowerState.shared.attach(panel)

        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in self?.mouse() } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseEntered, .mouseExited]) { [weak self] e in self?.mouse(); return e } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] e in self?.scroll(e) ?? e } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in self?.key(e) ?? e } as Any)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.layout() }

        // ⌃⌥ Leertaste: Insel öffnen und offen halten, nochmal drücken schließt sie
        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            guard let self = self else { return }
            let pin = !(self.m.open && self.m.pinned)
            self.m.pinned = pin
            self.m.setOpen(pin)
            self.panel.ignoresMouseEvents = !pin
            if pin { self.panel.makeKey() }
        }
    }

    func layout() {
        screen = NotchController.notchScreen()
        let f = screen.frame
        let hasNotch = screen.safeAreaInsets.top > 0
        if hasNotch, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            m.notchW = f.width - l.width - r.width
            m.notchH = screen.safeAreaInsets.top
        } else {
            m.notchW = 186
            m.notchH = NSStatusBar.system.thickness
        }
        m.openW = min(660, f.width - 24)
        m.noteW = min(440, f.width - 24)
        let w = min(f.width, m.openW + 120), h: CGFloat = 520
        let rect = NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
        if panel == nil { panel = NotchPanel(frame: rect) } else { panel.setFrame(rect, display: true) }
    }

    // MARK: Maus: Nähe und Hover

    private func mouse() {
        let p = NSEvent.mouseLocation
        let f = screen.frame
        let fromTop = f.maxY - p.y
        let cx = f.midX
        // Ruhezustand und Maus weit weg: sofort zurück. Der Handler läuft bei jeder Mausbewegung
        // am ganzen Bildschirm, darf dann also nichts anfassen (kein SwiftUI, kein WindowServer).
        if !m.open && m.note == nil && m.toast == nil && m.prox == 0 && panel.ignoresMouseEvents {
            let far = 150 + 10   // Nähe-Radius plus Rand
            let outside = p.x < f.minX || p.x > f.maxX || p.y < f.minY || p.y > f.maxY + 1
            if outside || fromTop > m.notchH + CGFloat(far) || abs(p.x - cx) > max(m.compactW, m.noteW) / 2 + CGFloat(far) { return }
        }
        guard p.x >= f.minX, p.x <= f.maxX, p.y >= f.minY, p.y <= f.maxY + 1 else {
            m.setProx(0); scheduleClose(); setIgnoresMouse(true); return
        }
        let bw = m.note != nil ? m.noteW : m.compactW
        let bh = m.note != nil ? m.notchH + 56 : m.notchH
        let dx = max(0, abs(p.x - cx) - bw / 2)
        let dy = max(0, fromTop - bh)
        let d = hypot(dx, dy)
        let raw = max(0, min(1, 1 - d / 150))
        let prox = raw * raw * (3 - 2 * raw)

        if !m.open {
            if d <= 2 {
                closeWork?.cancel(); closeWork = nil
                m.setOpen(true)
            } else {
                m.setProx(prox)
            }
        } else {
            // Nur die offene Insel selbst (plus 8 px gegen Zittern) hält sie offen
            let size = islandSize
            let inside = abs(p.x - cx) <= size.width / 2 + 8 && fromTop <= size.height + 8
            if inside { closeWork?.cancel(); closeWork = nil } else { scheduleClose() }
        }
        // Mausklicks und Wischen dort annehmen, wo die Insel ist, sonst gehen sie an die App darunter
        let s = islandSize
        let over = abs(p.x - cx) <= s.width / 2 + 8 && fromTop <= s.height + (m.toast != nil ? 50 : 8)
        setIgnoresMouse(!(over && (m.open || m.note != nil)))
    }

    /// Nur bei echter Änderung setzen: jeder Aufruf ist sonst ein Gang zum WindowServer.
    private func setIgnoresMouse(_ v: Bool) {
        if panel.ignoresMouseEvents != v { panel.ignoresMouseEvents = v }
    }

    /// Gemessene Größe; falls noch keine Messung da ist, die erwartete Größe.
    private var islandSize: CGSize {
        let s = m.islandSize
        if m.open && s.width < m.openW { return CGSize(width: m.openW + 22, height: m.notchH + (m.pageHeights[m.page] ?? 240)) }
        if !m.open && m.note != nil && s.width < m.noteW { return CGSize(width: m.noteW + 18, height: m.notchH + 56) }
        return s
    }

    private func scheduleClose() {
        guard m.open, !m.pinned, closeWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.closeWork = nil
            if !self.m.pinned { self.m.setOpen(false); self.m.setProx(0) }
        }
        closeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: w)
    }

    private func key(_ e: NSEvent) -> NSEvent? {
        guard m.open else { return e }
        switch e.keyCode {
        case UInt16(kVK_Escape):
            if case .pages = m.panel { m.pinned = false; m.setOpen(false) } else { m.show(.pages) }
            return nil
        case UInt16(kVK_RightArrow): if m.panel == .pages { m.goTo(page: m.page + 1) }; return nil
        case UInt16(kVK_LeftArrow): if m.panel == .pages { m.goTo(page: m.page - 1) } else { m.show(.pages) }; return nil
        default: return e
        }
    }

    // MARK: Wischen: eine Seite pro Wisch, Nachlauf wird ignoriert

    private func scroll(_ e: NSEvent) -> NSEvent? {
        guard m.open, m.panel == .pages else { return e }
        if !e.momentumPhase.isEmpty { return swipe != nil || abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? nil : e }
        let W = m.openW
        if e.phase.isEmpty {
            // klassisches Mausrad oder Trackpad ohne Phasen: ein Schritt pro Ruck
            guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), abs(e.scrollingDeltaX) > 2 else { return e }
            if Date().timeIntervalSince(lastWheelPage) > 0.45 {
                lastWheelPage = Date()
                m.goTo(page: m.page + (e.scrollingDeltaX < 0 ? 1 : -1))
            }
            return nil
        }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
            swipe = (m.page, 0, false, [])
            return e
        }
        guard var s = swipe else { return e }
        if e.phase.contains(.changed) {
            if s.committed { return nil }
            if s.acc == 0 && abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) { swipe = nil; return e }
            s.acc += e.scrollingDeltaX
            let now = e.timestamp
            s.hist.append((now, s.acc)); s.hist.removeAll { now - $0.0 > 0.1 }
            let dir = s.acc < 0 ? 1 : -1
            let hasNext = s.start + dir >= 0 && s.start + dir < m.pageCount
            var off = s.acc
            if !hasNext { off = (off * W * 0.35) / (W + 0.35 * abs(off)) }
            var v: CGFloat = 0
            if s.hist.count > 1, let a = s.hist.first, let b = s.hist.last, b.0 > a.0 { v = (b.1 - a.1) / CGFloat(b.0 - a.0) }
            if hasNext && (abs(s.acc) > W * 0.2 || (abs(v) > 700 && abs(s.acc) > 18)) {
                s.committed = true
                swipe = s
                m.goTo(page: s.start + dir)
                return nil
            }
            m.dragOffset = off
            swipe = s
            return nil
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            if !s.committed { withAnimation(Springs.neutral) { m.dragOffset = 0 } }
            swipe = nil
            return nil
        }
        return nil
    }
}

/// Globale Tastenkombination ohne Bedienungshilfen-Freigabe (Carbon).
final class HotKey {
    private var ref: EventHotKeyRef?
    private static var action: (() -> Void)?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4E544348), id: 1)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}
