import Foundation

/// Spielt typische Arbeitstage mit erfundenen Messungen durch und prüft die erkannten Blöcke.
/// Läuft nur mit NOTCH_DATA_DIR auf einem leeren Testordner, nie auf den echten Dateien.
/// Nimmt die Kunden aus config.example.json (Studio Nord, Café Linde, Agentur Kranich).
enum SelfTest {
    static func run() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard env["NOTCH_DATA_DIR"] != nil else {
            print("Abbruch: NOTCH_DATA_DIR muss auf einen Testordner zeigen."); return false
        }
        let cfg = AppConfig.load()
        let store = BlockStore(cfg: cfg)
        let tr = Tracker(cfg: cfg, store: store)
        var closed: [Block] = []
        tr.onClosed = { closed.append($0) }

        let dt = cfg.tracking.sample_seconds
        var t = Date().addingTimeInterval(-8 * 3600)
        var idle: Double = 0
        let resolve: [String: Any] = ["ok": true, "project": "NORD", "timeline": "Imagefilm Frühling - ROHSCHNITT 01 - 2026-11-27", "rendering": false]
        var rendering = resolve; rendering["rendering"] = true
        let aePath = "/Users/x/Projekte/Agentur Kranich/Linde/Sommerkarte_v3.aep"

        func step(minutes: Double, front: String, resolve r: [String: Any]?, ae: String? = nil, aeCPU: Double = 0, idleGrows: Bool = false) {
            let n = Int(minutes * 60 / dt)
            for _ in 0..<n {
                t = t.addingTimeInterval(dt)
                idle = idleGrows ? idle + dt : 5
                tr.evaluate(Sample(now: t, frontBundle: front, idle: idle, resolve: r, aeDocument: ae, aeCPU: aeCPU))
            }
        }
        var ok = true
        func expect(_ name: String, _ cond: Bool, _ info: String) {
            print((cond ? "OK   " : "FEHL ") + name + " · " + info); if !cond { ok = false }
        }
        let R = Tracker.resolveID, chrome = "com.google.Chrome", AE = "com.adobe.AfterEffectsBeta.application"

        // 1) Schneiden, nachdenken, kurz im Browser, weiter, dann lange weg
        step(minutes: 30, front: R, resolve: resolve)
        step(minutes: 6, front: R, resolve: resolve, idleGrows: true)          // Denkpause 6 Min.
        step(minutes: 2, front: chrome, resolve: resolve)                       // kurz recherchieren
        step(minutes: 10, front: R, resolve: resolve)
        step(minutes: 25, front: R, resolve: resolve, idleGrows: true)         // weggegangen
        if let b = closed.last {
            expect("Arbeitsblock mit Pausen", abs(b.seconds / 60 - 51) < 0.6, "\(Fmt.hm(b.seconds)) h, erwartet 0:51 (30+6+2+10+3)")
            expect("Kunde aus Resolve-Projekt", b.client == "Studio Nord" && b.project == "Imagefilm Frühling", "\(b.client) · \(b.project)")
        } else { expect("Arbeitsblock mit Pausen", false, "kein Block") }

        // 2) Rendern, während man nichts anfasst und im Browser ist
        idle = 0
        step(minutes: 1, front: R, resolve: resolve)
        step(minutes: 40, front: chrome, resolve: rendering, idleGrows: true)
        step(minutes: 12, front: chrome, resolve: resolve, idleGrows: true)
        if let b = closed.last {
            expect("Renderzeit zählt", abs(b.seconds / 60 - 41) < 0.6, "\(Fmt.hm(b.seconds)) h, davon gerendert \(Fmt.hm(b.render_seconds))")
        }

        // 3) After Effects im Ordner von Agentur Kranich, aber ein Projekt für Café Linde: Linde gewinnt (priority). Danach 5 Min. Browser.
        idle = 0
        step(minutes: 20, front: AE, resolve: nil, ae: aePath)
        step(minutes: 5, front: chrome, resolve: nil, ae: aePath)
        if let b = closed.last {
            expect("After Effects, Kunde über Ordner", b.client == "Café Linde" && b.project == "Sommerkarte", "\(b.client) · \(b.project)")
            expect("Browser länger als 3 Min. beendet den Block", abs(b.seconds / 60 - 20) < 0.6, Fmt.hm(b.seconds))
        }

        // 4) After Effects rendert im Hintergrund (hohe Prozessorlast)
        step(minutes: 1, front: AE, resolve: nil, ae: aePath)
        step(minutes: 15, front: chrome, resolve: nil, ae: aePath, aeCPU: 6, idleGrows: true)
        step(minutes: 5, front: chrome, resolve: nil, ae: aePath, aeCPU: 0.1)
        if let b = closed.last {
            expect("After-Effects-Rendern zählt", abs(b.seconds / 60 - 16) < 0.6, "\(Fmt.hm(b.seconds)) h, gerendert \(Fmt.hm(b.render_seconds))")
        }

        // 5) Nur kurz reingeschaut: unter 2 Minuten wird nicht gespeichert
        let before = store.blocks.count
        idle = 0
        step(minutes: 1, front: R, resolve: resolve)
        step(minutes: 5, front: chrome, resolve: resolve)
        expect("Kurzer Blick wird verworfen", store.blocks.count == before, "\(store.blocks.count - before) neue Blöcke")

        // 6) Projektwechsel direkt
        idle = 0
        let other: [String: Any] = ["ok": true, "project": "NORD", "timeline": "Herbstkampagne - GESTALTUNG 06", "rendering": false]
        let n0 = closed.count
        step(minutes: 10, front: R, resolve: resolve)
        step(minutes: 10, front: R, resolve: other)
        step(minutes: 5, front: chrome, resolve: other)
        expect("Wechsel der Timeline gibt zwei Blöcke", closed.count == n0 + 2,
               closed.suffix(2).map { "\($0.project) \(Fmt.hm($0.seconds))" }.joined(separator: ", "))

        // Dateien
        let file = Paths.autoFile(cfg.client(named: "Studio Nord"))
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }?.count ?? 0
        expect("Blöcke in auto-zeiten.json gespeichert", saved >= 3, "\(saved) Blöcke in \(file.lastPathComponent)")
        print(ok ? "Alle Prüfungen bestanden." : "Mindestens eine Prüfung fehlgeschlagen.")
        return ok
    }
}
