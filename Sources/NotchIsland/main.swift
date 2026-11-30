import AppKit
import SwiftUI

signal(SIGPIPE, SIG_IGN)

final class AppDelegate: NSObject, NSApplicationDelegate {
    var cfg: AppConfig!
    var store: BlockStore!
    var tracker: Tracker!
    var model: IslandModel!
    var controller: NotchController!
    private var timers: [Timer] = []
    private var notesOffset: UInt64 = 0
    private var notesSource: DispatchSourceFileSystemObject?

    func applicationDidFinishLaunching(_ n: Notification) {
        // nur eine Insel gleichzeitig
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil); return
        }
        // Beim ersten Start fragen, wo Zeiten und Einstellungen liegen sollen
        if Paths.chosenRoot == nil { DataFolder.askFirstTime() }
        cfg = AppConfig.load()
        store = BlockStore(cfg: cfg)
        tracker = Tracker(cfg: cfg, store: store)
        model = IslandModel(cfg: cfg, store: store, tracker: tracker)
        controller = NotchController(model: model)
        controller.setup()

        tracker.onChange = { [weak self] in self?.model.refresh(files: false) }
        tracker.onClosed = { [weak self] b in
            guard let self = self, b.seconds >= 5 * 60 else { return }
            let who = b.client.isEmpty ? "Kunde noch offen" : "für \(b.client)"
            self.model.push(Note(symbol: "timer", color: Palette.blue, title: "Zeit erfasst",
                                 text: "\(b.project) · \(Fmt.hm(b.seconds)) h \(who)", page: 1, app: b.app))
        }
        model.refresh()
        tracker.start()

        // Abrechnungsdateien können sich von außen ändern (Sync, Hand). Angezeigt werden sie nur in der
        // offenen Insel: die liest beim Öffnen frisch (IslandModel.setOpen), im Hintergrund reichen 5 Minuten.
        addTimer(5 * 60) { [weak self] in self?.model.refresh() }
        startNotesWatch()
        debugShow()
    }

    /// Wiederholender Timer mit Spielraum, damit macOS Aufwachvorgänge bündeln kann.
    private func addTimer(_ every: TimeInterval, _ block: @escaping () -> Void) {
        let t = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { _ in block() }
        t.tolerance = every * 0.2
        timers.append(t)
    }

    func applicationWillTerminate(_ n: Notification) { tracker?.shutdown() }

    /// Meldungen von Agenten: eine JSON-Zeile pro Meldung in ~/Library/Application Support/Notch Island/meldungen.jsonl,
    /// z. B. {"titel":"Claude ist fertig","text":"Rohschnitt liegt in der Timeline","art":"fertig","app":"claude"}
    /// "app" (optional) zeigt das Logo des Programms statt des Symbols.
    /// Die Datei wird vom System beobachtet statt alle 3 s gelesen: die App schläft, bis ein Agent etwas anhängt.
    private func startNotesWatch() {
        let url = Paths.inbox
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        notesOffset = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
        watchNotes(url)
        // Rückfall, falls ein Ereignis verloren geht (z. B. ein Sync-Dienst ersetzt die Datei)
        addTimer(2 * 60) { [weak self] in self?.readNewNotes(url) }
    }

    private func watchNotes(_ url: URL) {
        notesSource?.cancel(); notesSource = nil
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self = self, let src = src else { return }
            if !src.data.intersection([.delete, .rename]).isEmpty {
                // Datei ersetzt oder gelöscht: kurz warten, neu anmelden, dann lesen
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.watchNotes(url); self.readNewNotes(url) }
            } else {
                self.readNewNotes(url)
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        notesSource = src
    }

    private func readNewNotes(_ url: URL) {
            guard let h = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            if size < self.notesOffset { self.notesOffset = 0 }
            guard size > self.notesOffset else { return }
            try? h.seek(toOffset: self.notesOffset)
            let data = h.readDataToEndOfFile()
            self.notesOffset = size
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                let art = (j["art"] as? String) ?? "agent"
                let (sym, col, page): (String, Color, Int?) = {
                    switch art {
                    case "fertig": return ("checkmark", Palette.green, nil)
                    case "zeit": return ("timer", Palette.blue, 1)
                    default: return ("sparkles", Palette.orange, nil)
                    }
                }()
                self.model.push(Note(symbol: sym, color: col, title: (j["titel"] as? String) ?? "Meldung",
                                     text: (j["text"] as? String) ?? "", page: page, app: j["app"] as? String))
            }
    }

    /// Für Screenshots und Tests: NOTCH_SHOW=kunden|projekte|hitze|detail:<Kunde>|take|note
    private func debugShow() {
        guard let s = ProcessInfo.processInfo.environment["NOTCH_SHOW"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            if s == "note" {
                model.push(Note(symbol: "sparkles", color: Palette.orange, title: "Claude Code ist fertig",
                                text: "Rohschnitt liegt in der Timeline", page: nil, app: "claude"))
                return
            }
            model.pinned = true
            model.setOpen(true)
            controller.panel.ignoresMouseEvents = false
            switch s {
            case "projekte": model.goTo(page: 1)
            case "hitze": model.goTo(page: IslandModel.heatPage)
            case "take": model.startTake()
            default:
                if s.hasPrefix("detail:") { model.show(.detail(String(s.dropFirst(7)))) }
            }
        }
    }
}

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run() ? 0 : 1)
}
if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    MainActor.assumeIsolated { Render.run(to: CommandLine.arguments[i + 1]) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
