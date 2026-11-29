import AppKit
import SwiftUI

/// Rendert die Zustände der Insel als PNG (für Vorschau-Bilder ohne Bildschirmaufnahme).
/// Aufruf: NotchIsland --render <Ordner>
enum Render {
    @MainActor static func run(to dir: String) {
        RenderFlag.active = true
        let cfg = AppConfig.load()
        let store = BlockStore(cfg: cfg)
        let tracker = Tracker(cfg: cfg, store: store)
        let m = IslandModel(cfg: cfg, store: store, tracker: tracker)
        m.notchW = 186; m.notchH = 32; m.openW = 660
        m.refresh()

        // laufender Beispielblock, damit „Gerade“ und die kleine Anzeige etwas zeigen
        m.live = Block(id: "demo", key: "resolve|NORD|Imagefilm Frühling", client: "Studio Nord", project: "Imagefilm Frühling",
                       detail: "NORD · Imagefilm Frühling - ROHSCHNITT 01", app: "DaVinci Resolve",
                       start: Date().addingTimeInterval(-6130), end: Date(), render_seconds: 0, status: "läuft", uebernommen_am: nil)

        func shot(_ name: String, height: CGFloat = 420, _ setup: () -> Void) {
            setup()
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.17), Color(red: 0.09, green: 0.07, blue: 0.15)], startPoint: .top, endPoint: .bottom)
                IslandRoot(m: m)
            }.frame(width: 780, height: height)
            for _ in 0..<3 {   // mehrmals, damit gemessene Seitenhöhen ankommen
                let r = ImageRenderer(content: view); r.scale = 2
                _ = r.nsImage
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            let r = ImageRenderer(content: view); r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
                print("geschrieben: \(name).png")
            }
        }
        shot("0-kompakt", height: 90) { m.open = false; m.note = nil; m.prox = 0 }
        shot("1-naehe", height: 90) { m.open = false; m.prox = 1 }
        shot("2-meldung", height: 140) {
            m.prox = 0
            m.note = Note(symbol: "timer", color: Palette.blue, title: "Zeit erfasst", text: "Imagefilm Frühling · 1:42 h für Studio Nord", page: 1, app: "DaVinci Resolve")
        }
        shot("2b-meldung-claude", height: 140) {
            m.note = Note(symbol: "checkmark", color: Palette.green, title: "Claude ist fertig", text: "notch-island · 4 Min.", page: nil, app: "claude")
        }
        shot("2c-meldung-codex", height: 140) {
            m.note = Note(symbol: "checkmark", color: Palette.green, title: "Codex ist fertig", text: "website · 12 Min.", page: nil, app: "codex")
        }
        m.note = nil; m.open = true
        shot("3-kunden") { m.panel = .pages; m.page = 0 }
        let hid = m.hideMoney
        shot("3b-kunden-zensiert") { m.hideMoney = true }
        shot("7b-detail-zensiert", height: 470) { m.panel = .detail("Studio Nord") }
        m.hideMoney = hid; m.panel = .pages; m.page = 0
        shot("4-projekte") { m.page = 1 }
        shot("9-hitze", height: 470) {
            _ = m.heatMonitor.sample(); Thread.sleep(forTimeInterval: 1.5)
            m.heat = m.heatMonitor.sample(); m.thermal = ProcessInfo.processInfo.thermalState
            m.page = IslandModel.heatPage
        }
        m.page = 0
        shot("7-detail", height: 470) { m.panel = .detail("Studio Nord") }
        shot("8-uebernehmen") {
            m.takeRows = [
                TakeRow(id: "a", client: "Studio Nord", project: "Imagefilm Frühling", month: "2026-11", blockIds: ["x"], seconds: 6130, minutes: 105, include: true),
                TakeRow(id: "b", client: "Café Linde", project: "Sommerkarte", month: "2026-11", blockIds: ["y"], seconds: 2880, minutes: 45, include: true),
                TakeRow(id: "c", client: "", project: "Neues Projekt", month: "2026-11", blockIds: ["z"], seconds: 1500, minutes: 30, include: true)
            ]
            m.panel = .take
        }
    }
}
