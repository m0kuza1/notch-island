import AppKit
import Combine
import SwiftUI

enum Panel: Equatable { case pages, detail(String), take }

struct Note: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let color: Color
    let title: String
    let text: String
    let page: Int?
    /// Programm, dessen Logo die Meldung zeigt (z. B. "claude", "codex", "DaVinci Resolve"); sonst das Symbol
    var app: String? = nil
}

/// Eine Zeile beim Übernehmen: alle offenen Blöcke eines Projekts in einem Monat.
struct TakeRow: Identifiable, Equatable {
    let id: String
    var client: String
    let project: String
    let month: String
    let blockIds: [String]
    let seconds: Double
    var minutes: Int
    var include: Bool
}

// Apple-Federn: Öffnen mit leichtem Nachschwingen, Schließen und Neutrales ohne.
enum Springs {
    static let open = Animation.spring(response: 0.5, dampingFraction: 0.78)
    static let close = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static let neutral = Animation.spring(response: 0.38, dampingFraction: 1)
    static let note = Animation.spring(response: 0.52, dampingFraction: 0.72)
    static let page = Animation.spring(response: 0.45, dampingFraction: 0.86)
}

final class IslandModel: ObservableObject {
    @Published var open = false
    @Published var prox: CGFloat = 0
    @Published var page = 0
    @Published var dragOffset: CGFloat = 0
    @Published var panel: Panel = .pages
    @Published var note: Note?
    @Published var pinned = false
    /// Beträge zensieren (z. B. beim Bildschirm teilen). Bleibt nach Neustart erhalten.
    @Published var hideMoney = UserDefaults.standard.bool(forKey: "hideMoney") {
        didSet { UserDefaults.standard.set(hideMoney, forKey: "hideMoney") }
    }
    @Published var clients: [ClientSummary] = []
    @Published var live: Block?
    @Published var liveRendering = false
    /// Block läuft noch (Überbrückung), aber gerade nicht im Programm: Zeit steht, Anzeige grau
    @Published var livePaused = false
    @Published var today: [Block] = []
    @Published var openBlocks: [Block] = []
    @Published var aeTrusted = false
    @Published var takeRows: [TakeRow] = []
    @Published var toast: String?
    @Published var busy = false
    @Published var pageHeights: [Int: CGFloat] = [:]
    /// false direkt nach dem Öffnen: nur die sichtbare Seite ist gebaut
    @Published var pagesWarm = false
    @Published var heat: [HeatGroup]? = nil
    @Published var thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    /// Zeilen, für die Beenden geschickt wurde: wann, damit nach ein paar Sekunden „Sofort beenden“ erscheint
    @Published var heatQuit: [String: Date] = [:]

    var notchW: CGFloat = 186
    var notchH: CGFloat = 32
    var openW: CGFloat = 660
    var noteW: CGFloat = 440
    let pageCount = 3
    static let heatPage = 2
    /// Zuletzt gemessene Größe der Insel (für die Maus-Erkennung im Fenster).
    var islandSize: CGSize = .zero

    let cfg: AppConfig
    let store: BlockStore
    let tracker: Tracker
    private var pendingNotes: [Note] = []
    private var noteTimer: Timer?
    private var toastTimer: Timer?
    let heatMonitor = HeatMonitor()
    private var heatTimer: Timer?
    private var heatSub: AnyCancellable?
    private let heatQueue = DispatchQueue(label: "notch.heat", qos: .utility)

    init(cfg: AppConfig, store: BlockStore, tracker: Tracker) {
        self.cfg = cfg; self.store = store; self.tracker = tracker
        // Messen nur, solange die Hitze-Seite offen ist: sonst heizt die Messung selbst mit
        heatSub = Publishers.CombineLatest3($open, $page, $panel)
            .map { o, p, pn in o && p == IslandModel.heatPage && pn == .pages }
            .removeDuplicates()
            .sink { [weak self] on in self?.setHeatSampling(on) }
    }

    var compactW: CGFloat { live != nil ? notchW + 140 : notchW }

    func color(for client: String) -> Color {
        cfg.client(named: client).map { Palette.named($0.color) } ?? Palette.gray
    }

    // MARK: Öffnen und Schließen

    func setOpen(_ v: Bool) {
        guard open != v else { return }
        // Nachbarseiten erst nach der Öffnen-Feder bauen (siehe PagesContainer.page)
        pagesWarm = false
        if v {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self = self, self.open else { return }
                self.pagesWarm = true
            }
        }
        // Daten frisch, sobald jemand hinschaut. Normalerweise schon beim Annähern geladen (setProx).
        // Sonst (Tastenkürzel) erst nach der Feder: Neuladen mitten im Öffnen kostet Bilder, die Insel ruckelt.
        if v && refreshIsStale {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self = self, self.refreshIsStale else { return }
                self.refresh()
            }
        }
        if v, let n = note {
            noteTimer?.invalidate(); note = nil
            if let p = n.page { panel = .pages; page = p }
        }
        withAnimation(v ? Springs.open : Springs.close) {
            open = v
            if !v { panel = .pages; dragOffset = 0 }
        }
        if !v { showNextNote(after: 0.65) }
    }

    func setProx(_ p: CGFloat) {
        guard abs(p - prox) > 0.01 || (p == 0 && prox != 0) else { return }
        // Maus kommt in die Nähe: jetzt vorladen, damit beim Öffnen nichts mehr neu gelesen werden muss
        if prox == 0 && p > 0 && !open && refreshIsStale { refresh() }
        withAnimation(Springs.neutral) { prox = p }
    }

    func goTo(page p: Int) {
        let n = max(0, min(pageCount - 1, p))
        withAnimation(Springs.page) { panel = .pages; page = n; dragOffset = 0 }
    }

    func show(_ p: Panel) { withAnimation(Springs.open) { panel = p } }

    // MARK: Daten

    private var lastRefresh = Date.distantPast
    private var refreshIsStale: Bool { Date().timeIntervalSince(lastRefresh) > 20 }

    /// `files: false` = nur Live-Zustand aus dem Speicher (für jeden Tracker-Takt). Die Kundendateien
    /// auf der Platte werden nur gelesen, wenn die Insel offen ist oder ausdrücklich alles neu soll.
    func refresh(files: Bool = true) {
        if files || open {
            lastRefresh = Date()
            clients = ClientLoader.load(cfg: cfg, store: store)
        }
        // Start und Ende der Erfassung weich animieren (Insel wächst per Feder, Inhalt materialisiert)
        let next = tracker.current
        let paused = next != nil && !tracker.activeNow
        if (next == nil) != (live == nil) || next?.key != live?.key {
            withAnimation(next != nil ? Springs.note : Springs.close) {
                live = next; liveRendering = tracker.rendering; livePaused = paused
            }
        } else {
            live = next
            if liveRendering != tracker.rendering || livePaused != paused {
                withAnimation(Springs.neutral) { liveRendering = tracker.rendering; livePaused = paused }
            }
        }
        today = store.today()
        openBlocks = store.open.filter { $0.status == "erkannt" && cfg.isBillable($0.client) }
        aeTrusted = tracker.aeTrusted
    }

    // MARK: Meldungen

    func push(_ n: Note) {
        pendingNotes.append(n)
        if note == nil && !open { showNextNote(after: 0) }
    }

    private func showNextNote(after delay: TimeInterval) {
        guard !pendingNotes.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, !self.open, self.note == nil, !self.pendingNotes.isEmpty else { return }
            let n = self.pendingNotes.removeFirst()
            withAnimation(Springs.note) { self.note = n }
            self.noteTimer?.invalidate()
            self.noteTimer = Timer.scheduledTimer(withTimeInterval: 4.6, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                withAnimation(Springs.close) { self.note = nil }
                self.showNextNote(after: 0.7)
            }
        }
    }

    func showToast(_ t: String) {
        withAnimation(Springs.neutral) { toast = t }
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
            withAnimation(Springs.neutral) { self?.toast = nil }
        }
    }

    // MARK: Übernehmen

    func startTake() {
        tracker.split()
        refresh()
        let step = cfg.tracking.round_to_minutes
        var groups: [String: TakeRow] = [:]
        var order: [String] = []
        for b in store.open where b.status == "erkannt" && cfg.isBillable(b.client) {   // nicht abrechenbare zählen ohne Übernehmen
            let month = Fmt.monthKey(b.start)
            let gid = "\(b.client)|\(b.key)|\(month)"
            if var g = groups[gid] {
                g = TakeRow(id: gid, client: g.client, project: g.project, month: month, blockIds: g.blockIds + [b.id],
                            seconds: g.seconds + b.seconds, minutes: 0, include: true)
                groups[gid] = g
            } else {
                groups[gid] = TakeRow(id: gid, client: b.client, project: b.project, month: month, blockIds: [b.id],
                                      seconds: b.seconds, minutes: 0, include: true)
                order.append(gid)
            }
        }
        takeRows = order.compactMap { groups[$0] }.map { r in
            var r = r
            r.minutes = Int(max(step, (r.seconds / 60 / step).rounded() * step))
            return r
        }
        show(.take)
    }

    func cycleClient(_ row: TakeRow) {
        let names = cfg.clients.filter(\.isBillable).map(\.name)
        guard let i = takeRows.firstIndex(of: row), !names.isEmpty else { return }
        let next = names[((names.firstIndex(of: row.client) ?? -1) + 1) % names.count]
        takeRows[i].client = next
        store.reassign(ids: row.blockIds, to: next)
        if let key = store.blocks.first(where: { $0.id == row.blockIds.first })?.key, tracker.current?.key == key {
            tracker.reassignCurrent(to: next)
        }
        refresh()
    }

    func adjust(_ row: TakeRow, by delta: Int) {
        guard let i = takeRows.firstIndex(of: row) else { return }
        takeRows[i].minutes = max(0, takeRows[i].minutes + delta)
    }

    func toggle(_ row: TakeRow) {
        guard let i = takeRows.firstIndex(of: row) else { return }
        takeRows[i].include.toggle()
    }

    /// Schreibt die bestätigten Zeilen über helpers/uebernehmen.py in die Abrechnungsdateien.
    func commitTake() {
        let rows = takeRows.filter { $0.include && !$0.client.isEmpty && $0.minutes > 0 }
        guard !rows.isEmpty, !busy else { return }
        busy = true
        var jobs: [(ClientCfg, String, [TakeRow])] = []
        for (key, rs) in Dictionary(grouping: rows, by: { "\($0.client)|\($0.month)" }) {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            if let c = cfg.client(named: parts[0]) { jobs.append((c, parts[1], rs)) }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var ok: [String] = [], failed: [String] = [], addedCount = 0
            for (c, month, rs) in jobs {
                let req: [String: Any] = [
                    "file": Paths.trackingFile(c).path, "month": month, "client": c.name,
                    "hourly_rate": c.hourly_rate ?? 0,
                    "entries": rs.map { ["project": $0.project, "minutes": $0.minutes, "block_ids": $0.blockIds] }
                ]
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                p.arguments = ["-I", Paths.helpers.appendingPathComponent("uebernehmen.py").path]
                let inP = Pipe(), outP = Pipe()
                p.standardInput = inP; p.standardOutput = outP; p.standardError = Pipe()
                do {
                    try p.run()
                    inP.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: req))
                    try inP.fileHandleForWriting.close()
                    let out = outP.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    let j = (try? JSONSerialization.jsonObject(with: out)) as? [String: Any]
                    if p.terminationStatus == 0, (j?["ok"] as? Bool) == true {
                        ok += rs.flatMap(\.blockIds)
                        addedCount += (j?["added"] as? [Any])?.count ?? 0
                    } else { failed.append(c.name) }
                } catch { failed.append(c.name) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.store.markTaken(ids: ok)
                self.busy = false
                self.refresh()
                if failed.isEmpty {
                    self.showToast(addedCount == 1 ? "1 Eintrag übernommen" : "\(addedCount) Einträge übernommen")
                    self.goTo(page: 0)
                } else {
                    self.showToast("Nicht gespeichert für: \(failed.joined(separator: ", "))")
                }
            }
        }
    }

    // MARK: Hitze

    private func setHeatSampling(_ on: Bool) {
        heatTimer?.invalidate(); heatTimer = nil
        guard on else { return }
        heatQueue.async { [weak self] in
            self?.heatMonitor.reset()
            _ = self?.heatMonitor.sample()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.sampleHeat() }
        heatTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sampleHeat() }
    }

    func sampleHeat() {
        heatQueue.async { [weak self] in
            guard let self = self, let list = self.heatMonitor.sample() else { return }
            DispatchQueue.main.async {
                let alive = Set(list.map(\.id) + list.flatMap { $0.procs.map { "pid:\($0.id)" } })
                // ohne Animation: eine Feder alle 2 Sekunden hält die Insel dauernd am Zeichnen und kostet selbst Strom
                self.heat = list
                self.thermal = ProcessInfo.processInfo.thermalState
                self.heatQuit = self.heatQuit.filter { alive.contains($0.key) }
            }
        }
    }

    func quit(_ g: HeatGroup) {
        let force = heatQuit[g.id].map { Date().timeIntervalSince($0) > 3 } ?? false
        HeatMonitor.quit(g, force: force)
        heatQuit[g.id] = force ? Date.distantPast : Date()
        showToast(force ? "\(g.name) sofort beendet" : "\(g.name) wird beendet")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.sampleHeat() }
    }

    func quit(_ p: HeatProc) {
        let key = "pid:\(p.id)"
        let force = heatQuit[key].map { Date().timeIntervalSince($0) > 3 } ?? false
        HeatMonitor.quit(p, force: force)
        heatQuit[key] = force ? Date.distantPast : Date()
        showToast(force ? "\(p.name) sofort beendet" : "\(p.name) wird beendet")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.sampleHeat() }
    }

    // MARK: Datenordner

    func openDataFolder() { NSWorkspace.shared.open(Paths.root) }
}
