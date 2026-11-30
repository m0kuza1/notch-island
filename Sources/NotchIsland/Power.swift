import AppKit
import Combine

/// Wann sich Zeichnen lohnt. Ist die Insel nicht zu sehen (Bildschirm aus, Fenster verdeckt),
/// bleibt die Live-Uhr stehen; im Energiesparmodus läuft sie ohne Animation.
final class PowerState: ObservableObject {
    static let shared = PowerState()

    /// Insel ist gerade wirklich auf dem Bildschirm sichtbar.
    @Published private(set) var visible = true
    /// macOS-Energiesparmodus ist an.
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private weak var window: NSWindow?
    private var screensAsleep = false
    private var tokens: [NSObjectProtocol] = []

    func attach(_ w: NSWindow) {
        window = w
        let nc = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        tokens.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in self?.update() })
        tokens.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = true; self?.update()
        })
        tokens.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = false; self?.update()
        })
        tokens.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            let on = ProcessInfo.processInfo.isLowPowerModeEnabled
            if self?.lowPower != on { self?.lowPower = on }
        })
        update()
    }

    private func update() {
        let v = !screensAsleep && (window?.occlusionState.contains(.visible) ?? true)
        if v != visible { visible = v }
    }
}
