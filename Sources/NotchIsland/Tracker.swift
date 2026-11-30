import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

/// Was gerade bearbeitet wird.
struct Activity {
    let key: String
    let client: String
    let project: String
    let detail: String
    let app: String
    let rendering: Bool
}

/// Eingaben einer Messung. Getrennt, damit sich die Logik ohne echte Programme testen lässt.
struct Sample {
    var now: Date
    var frontBundle: String
    var idle: TimeInterval
    var resolve: [String: Any]?      // Antwort von resolve_probe.py, nil wenn Resolve nicht läuft
    var aeDocument: String?          // geöffnete .aep, nil wenn AE nicht läuft oder nicht lesbar
    var aeCPU: Double                // Prozessorkerne, die After Effects gerade nutzt
}

// MARK: - Resolve über den Python-Helfer

final class ResolveProbe {
    private var proc: Process?
    private var inPipe = Pipe()
    private var outPipe = Pipe()
    private var buffer = Data()
    private var lines: [String] = []
    private let lock = NSLock()
    private let sem = DispatchSemaphore(value: 0)

    private func startIfNeeded() {
        if let p = proc, p.isRunning { return }
        closePipes()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", Paths.helpers.appendingPathComponent("resolve_probe.py").path]
        inPipe = Pipe(); outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            // Leere Daten = Helfer beendet (EOF). Handler abmelden, sonst feuert er
            // endlos weiter und hält einen Prozessorkern dauerhaft auf 100 %.
            if d.isEmpty { h.readabilityHandler = nil; return }
            guard let self = self else { h.readabilityHandler = nil; return }
            self.lock.lock()
            self.buffer.append(d)
            while let nl = self.buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: self.buffer[self.buffer.startIndex..<nl], as: UTF8.self)
                self.buffer = Data(self.buffer[self.buffer.index(after: nl)...])
                self.lines.append(line)
                self.sem.signal()
            }
            self.lock.unlock()
        }
        do { try p.run(); proc = p } catch { proc = nil }
    }

    func stop() { proc?.terminate(); proc = nil; closePipes() }

    /// Alte Leitungen sauber schließen, bevor ein neuer Helfer startet.
    private func closePipes() {
        outPipe.fileHandleForReading.readabilityHandler = nil
        try? outPipe.fileHandleForReading.close()
        try? inPipe.fileHandleForWriting.close()
    }

    /// Blockiert bis zu 4 Sekunden. Nicht auf dem Main-Thread aufrufen.
    func poll() -> [String: Any]? {
        startIfNeeded()
        guard proc != nil else { return nil }
        lock.lock(); lines.removeAll(); lock.unlock()
        while sem.wait(timeout: .now()) == .success {}
        do { try inPipe.fileHandleForWriting.write(contentsOf: Data("poll\n".utf8)) } catch { stop(); return nil }
        guard sem.wait(timeout: .now() + 4) == .success else { return nil }
        lock.lock(); let line = lines.isEmpty ? nil : lines.removeFirst(); lock.unlock()
        guard let l = line, let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { return nil }
        return j
    }
}

// MARK: - After Effects über die Bedienungshilfen

enum AEReader {
    static func trusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Pfad der geöffneten .aep aus dem vorderen Fenster von After Effects.
    static func document(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &winRef) != .success {
            if AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &winRef) != .success { return nil }
        }
        guard let w = winRef, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let win = w as! AXUIElement
        var doc: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXDocumentAttribute as CFString, &doc) == .success, let s = doc as? String, !s.isEmpty {
            if let u = URL(string: s), u.isFileURL { return u.path }
            if s.hasSuffix(".aep") { return s }
        }
        var title: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &title) == .success, let t = title as? String,
           let r = t.range(of: #"/.*\.aep"#, options: .regularExpression) {
            return String(t[r])
        }
        return nil
    }
}

/// Prozessorzeit eines Prozesses in Sekunden (für die Render-Erkennung bei After Effects).
enum CPU {
    private static let timebase: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()

    static func seconds(pid: pid_t) -> Double? {
        var info = rusage_info_v2()
        let r = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard r == 0 else { return nil }
        return Double(info.ri_user_time + info.ri_system_time) * timebase / 1e9
    }
}

// MARK: - Tracker

final class Tracker {
    static let resolveID = "com.blackmagic-design.DaVinciResolve"
    static func isAE(_ id: String) -> Bool { id.hasPrefix("com.adobe.AfterEffects") }

    let cfg: AppConfig
    let store: BlockStore
    var onChange: (() -> Void)?
    var onClosed: ((Block) -> Void)?

    private(set) var current: Block?
    private(set) var rendering = false
    /// Gerade wirklich im Projekt (oder Rendern). false = Block ist nur überbrückt (anderes Programm, bis 3 Min.)
    private(set) var activeNow = false
    private var lastActive = Date.distantPast
    private var lastRender = Date.distantPast
    private var lastSave = Date.distantPast
    private var lastTick = Date.distantPast
    private var polling = false
    private let probe = ResolveProbe()
    private let probeQ = DispatchQueue(label: "notch.resolve")
    private var timer: Timer?
    private var aeCPULast: (t: Date, cpu: Double)?
    var aeTrusted = false

    init(cfg: AppConfig, store: BlockStore) { self.cfg = cfg; self.store = store }

    func start() {
        aeTrusted = AEReader.trusted(prompt: false)
        timer = Timer.scheduledTimer(withTimeInterval: cfg.tracking.sample_seconds, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 2
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.tick(force: false) }
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.pause() }
        }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.pause() }
        tick(force: true)
    }

    /// Bildschirm gesperrt oder Mac schläft: offenen Block beim letzten aktiven Moment beenden.
    func pause() { close(end: lastActive) ; onChange?() }

    func shutdown() { close(end: lastActive); probe.stop() }

    func tick(force: Bool = true) {
        let now = Date()
        if !force && now.timeIntervalSince(lastTick) < 2 { return }
        lastTick = now
        aeTrusted = AEReader.trusted(prompt: false)
        let front = NSWorkspace.shared.frontmostApplication
        let frontID = front?.bundleIdentifier ?? ""
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let running = NSWorkspace.shared.runningApplications
        let resolveRunning = running.contains { $0.bundleIdentifier == Tracker.resolveID }
        let aeApps = running.filter { Tracker.isAE($0.bundleIdentifier ?? "") }
        var aeDoc: String? = nil
        var aeLoad = 0.0
        if !aeApps.isEmpty {
            let main = aeApps.first { !($0.bundleIdentifier ?? "").contains("RenderEngine") }
            if aeTrusted, let p = main?.processIdentifier { aeDoc = AEReader.document(pid: p) }
            let cpu = aeApps.compactMap { CPU.seconds(pid: $0.processIdentifier) }.reduce(0, +)
            if let last = aeCPULast { aeLoad = (cpu - last.cpu) / max(1, now.timeIntervalSince(last.t)) }
            aeCPULast = (now, cpu)
        } else { aeCPULast = nil }

        let base = Sample(now: now, frontBundle: frontID, idle: idle, resolve: nil, aeDocument: aeDoc, aeCPU: aeLoad)
        if resolveRunning {
            guard !polling else { return }
            polling = true
            probeQ.async { [weak self] in
                let r = self?.probe.poll()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.polling = false
                    var s = base; s.resolve = r
                    self.evaluate(s)
                }
            }
        } else {
            probe.stop()
            evaluate(base)
        }
    }

    // MARK: Logik

    func projectLabel(_ s: String) -> String {
        let first = s.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces) ?? s
        return first.isEmpty ? s : first
    }

    func activity(for s: Sample) -> Activity? {
        let t = cfg.tracking
        let think = t.thinking_pause_minutes * 60
        if let r = s.resolve, (r["ok"] as? Bool) == true, let proj = r["project"] as? String {
            let tl = (r["timeline"] as? String) ?? ""
            let isRendering = (r["rendering"] as? Bool) ?? false
            if isRendering || (s.frontBundle == Tracker.resolveID && s.idle < think) {
                let label = projectLabel(tl.isEmpty ? proj : tl)
                let key = "resolve|\(proj)|\(label)"
                let client = store.learned[key] ?? cfg.resolve_projects[proj] ?? cfg.clientFor(text: proj + " " + tl) ?? ""
                return Activity(key: key, client: client, project: label, detail: tl.isEmpty ? proj : "\(proj) · \(tl)",
                                app: "DaVinci Resolve", rendering: isRendering)
            }
        }
        if let path = s.aeDocument {
            let aeFront = Tracker.isAE(s.frontBundle)
            let aeRendering = s.aeCPU >= 1.5
            if (aeFront && s.idle < think) || aeRendering {
                let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                let label = file.replacingOccurrences(of: #"[_ -]+[vV]\d+$"#, with: "", options: .regularExpression)
                let key = "ae|\(path)"
                let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
                let client = store.learned[key] ?? cfg.clientFor(text: path) ?? ""
                return Activity(key: key, client: client, project: label, detail: "\(folder)/\(file).aep",
                                app: "After Effects", rendering: aeRendering && !(aeFront && s.idle < 60))
            }
        }
        return nil
    }

    /// Kern der Erkennung:
    /// - Aktiv ist, wer in Resolve oder After Effects an einem Projekt sitzt und seit weniger als 10 Minuten
    ///   nichts angefasst hat (Denkpause zählt mit), oder wenn gerade gerendert wird.
    /// - Kurz in einem anderen Programm (bis 3 Minuten) und zurück zum selben Projekt: Zeit läuft durch.
    /// - Länger als 10 Minuten nichts angefasst: Block endet 3 Minuten nach der letzten Eingabe.
    /// - Projektwechsel: alter Block endet beim letzten aktiven Moment, neuer beginnt.
    func evaluate(_ s: Sample) {
        let t = cfg.tracking
        let now = s.now
        let act = activity(for: s)
        rendering = act?.rendering ?? false
        activeNow = act != nil
        if let a = act {
            if var cur = current, cur.key == a.key {
                if a.rendering { cur.render_seconds += min(now.timeIntervalSince(lastActive), t.sample_seconds * 2) }
                cur.end = now
                cur.detail = a.detail
                if cur.client != a.client {   // Kunde wurde in der Insel geändert
                    let old = cur.client
                    cur.client = a.client
                    store.upsert(cur); store.save(clients: [old, a.client])
                }
                current = cur
            } else {
                close(end: lastActive)
                current = Block(id: String(UUID().uuidString.prefix(8)).lowercased(), key: a.key, client: a.client,
                                project: a.project, detail: a.detail, app: a.app, start: now, end: now,
                                render_seconds: 0, status: "läuft", uebernommen_am: nil)
            }
            lastActive = now
            if a.rendering { lastRender = now }
            if let cur = current { store.upsert(cur) }
        } else if let cur = current {
            if s.idle >= t.thinking_pause_minutes * 60 {
                // Ende = 3 Min. nach der letzten Eingabe, aber nie vor dem Ende eines Renderings
                let lastInput = now.addingTimeInterval(-s.idle)
                let end = max(lastInput.addingTimeInterval(t.idle_tail_minutes * 60), lastRender)
                close(end: max(cur.start, min(lastActive, end)))
            } else if now.timeIntervalSince(lastActive) > t.other_app_grace_minutes * 60 {
                close(end: lastActive)
            }
        }
        if let cur = current, now.timeIntervalSince(lastSave) >= 60 {
            store.save(clients: [cur.client]); lastSave = now
        }
        onChange?()
    }

    private func close(end: Date) {
        guard var cur = current else { return }
        current = nil
        cur.end = max(cur.start, min(end, Date().addingTimeInterval(1)))
        if cur.seconds < cfg.tracking.min_block_minutes * 60 {
            store.remove(id: cur.id); store.save(clients: [cur.client]); return
        }
        cur.status = "erkannt"
        store.upsert(cur); store.save(clients: [cur.client])
        onClosed?(cur)
    }

    /// Vor dem Übernehmen: laufenden Block jetzt abschließen, damit nichts doppelt oder halb übernommen wird.
    /// Danach läuft nichts weiter: Ein neuer Block beginnt erst, wenn wieder echt in Resolve oder AE gearbeitet wird
    /// (spätestens beim nächsten Abfragen nach 15 s). So zeigt die Insel nach dem Übernehmen nicht sofort wieder „läuft“.
    func split() {
        guard let cur = current, Date().timeIntervalSince(cur.start) >= cfg.tracking.min_block_minutes * 60 else { return }
        close(end: Date())
        lastActive = Date()
    }

    func reassignCurrent(to client: String) {
        guard var cur = current else { return }
        cur.client = client; current = cur
    }
}
