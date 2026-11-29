import Foundation
import SwiftUI

/// Ein zusammenhängender Arbeitsblock an einem Projekt, automatisch erkannt.
struct Block: Codable, Identifiable, Equatable {
    var id: String
    var key: String
    var client: String          // "" = noch keinem Kunden zugeordnet
    var project: String
    var detail: String
    var app: String
    var start: Date
    var end: Date
    var render_seconds: Double
    var status: String          // "läuft" | "erkannt" | "übernommen"
    var uebernommen_am: Date?

    var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

/// Hält alle erkannten Blöcke. Jeder Kunde hat im Datenordner eine eigene Datei
/// `auto-zeiten.json` direkt neben der `tracking-data.json`. Nur auf dem Main-Thread benutzen.
final class BlockStore {
    let cfg: AppConfig
    private(set) var blocks: [Block] = []
    private(set) var learned: [String: String] = [:]

    private let enc: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601; return e
    }()
    private let dec: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    init(cfg: AppConfig) { self.cfg = cfg; load() }

    private var learnedURL: URL { Paths.data.appendingPathComponent("zuordnung.json") }

    func load() {
        var all: [Block] = []
        for u in cfg.clients.map({ Paths.autoFile($0) }) + [Paths.autoFile(nil)] {
            if let d = try? Data(contentsOf: u), let arr = try? dec.decode([Block].self, from: d) { all += arr }
        }
        // Nach einem Absturz oder Neustart ist ein „läuft“-Block einfach ein erkannter Block,
        // zu kurze Reste (unter der Mindestdauer) fallen weg
        let stale = all.filter { $0.status == "läuft" && $0.seconds < cfg.tracking.min_block_minutes * 60 }
        all.removeAll { b in stale.contains { $0.id == b.id } }
        for i in all.indices where all[i].status == "läuft" { all[i].status = "erkannt" }
        // Blöcke ohne Kunde nachträglich zuordnen, wenn die Konfiguration inzwischen einen kennt (z. B. ein neu angelegter Kunde)
        var moved = Set<String>()
        for i in all.indices where all[i].client.isEmpty {
            if let c = cfg.clientFor(text: all[i].key + " " + all[i].detail) { all[i].client = c; moved.insert(c) }
        }
        blocks = all.sorted { $0.start < $1.start }
        if !stale.isEmpty || !moved.isEmpty { save(clients: Set(stale.map(\.client)).union(moved).union(moved.isEmpty ? [] : [""])) }
        if let d = try? Data(contentsOf: learnedURL), let m = try? JSONDecoder().decode([String: String].self, from: d) { learned = m }
    }

    func upsert(_ b: Block) {
        if let i = blocks.firstIndex(where: { $0.id == b.id }) { blocks[i] = b } else { blocks.append(b) }
    }

    func remove(id: String) { blocks.removeAll { $0.id == id } }

    func save(clients: Set<String>) {
        for c in clients {
            let url = Paths.autoFile(cfg.client(named: c))
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let arr = blocks.filter { $0.client == c }.sorted { $0.start < $1.start }
            if let d = try? enc.encode(arr) { try? d.write(to: url, options: .atomic) }
        }
    }

    func saveAll() { save(clients: Set(cfg.clients.map(\.name) + [""])) }

    /// Einen Block einem anderen Kunden geben und sich die Wahl für dieses Projekt merken.
    func reassign(ids: [String], to client: String) {
        var touched: Set<String> = [client]
        for id in ids {
            guard let i = blocks.firstIndex(where: { $0.id == id }) else { continue }
            touched.insert(blocks[i].client)
            blocks[i].client = client
            learned[blocks[i].key] = client
        }
        save(clients: touched)
        if let d = try? JSONEncoder().encode(learned) { try? d.write(to: learnedURL, options: .atomic) }
    }

    func markTaken(ids: [String]) {
        var touched: Set<String> = []
        for id in ids {
            guard let i = blocks.firstIndex(where: { $0.id == id }) else { continue }
            blocks[i].status = "übernommen"; blocks[i].uebernommen_am = Date()
            touched.insert(blocks[i].client)
        }
        save(clients: touched)
    }

    var open: [Block] { blocks.filter { $0.status != "übernommen" } }

    func today() -> [Block] {
        let start = Calendar.current.startOfDay(for: Date())
        return blocks.filter { $0.end >= start }.sorted { $0.start > $1.start }
    }
}

// MARK: - Kunden aus den Abrechnungsdateien

struct Entry: Identifiable, Hashable {
    var id: String { project }
    let project: String
    let minutes: Double
}

struct ClientSummary: Identifiable {
    var id: String { name }
    let name: String
    let color: Color
    let rate: Double
    let target: Double?
    let hours: Double
    let amount: Double
    let entries: [Entry]
    let pendingSeconds: Double
    var billable = true
}

enum ClientLoader {
    static func load(cfg: AppConfig, store: BlockStore, month: String = Fmt.monthKey()) -> [ClientSummary] {
        cfg.clients.map { c in
            if !c.isBillable { return unbilled(c, store: store) }
            var rate = 0.0, target: Double? = nil, hours = 0.0, amount = 0.0
            var grouped: [String: Double] = [:], order: [String] = []
            if let d = try? Data(contentsOf: Paths.trackingFile(c)),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                let info = j["client_info"] as? [String: Any]
                rate = (info?["hourly_rate"] as? NSNumber)?.doubleValue ?? 0
                target = (info?["monthly_hours_target"] as? NSNumber)?.doubleValue
                if let m = (j["months"] as? [String: Any])?[month] as? [String: Any] {
                    hours = (m["total_hours_actual"] as? NSNumber)?.doubleValue ?? 0
                    amount = (m["total_amount"] as? NSNumber)?.doubleValue ?? hours * rate
                    for e in (m["entries_actual"] as? [[String: Any]]) ?? [] {
                        let p = (e["project"] as? String) ?? "Ohne Namen"
                        let mins = (e["minutes"] as? NSNumber)?.doubleValue ?? 0
                        if grouped[p] == nil { order.append(p) }
                        grouped[p, default: 0] += mins
                    }
                }
            }
            // Satz und Ziel aus config.json haben Vorrang vor der Datei
            if let r = c.hourly_rate { rate = r; if hours > 0 && amount == 0 { amount = hours * r } }
            if let t = c.monthly_hours_target { target = t }
            let entries = order.map { Entry(project: $0, minutes: grouped[$0] ?? 0) }.sorted { $0.minutes > $1.minutes }
            let monthStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
            let pending = store.open.filter { $0.client == c.name && $0.start >= monthStart }.reduce(0) { $0 + $1.seconds }
            return ClientSummary(name: c.name, color: Palette.named(c.color), rate: rate, target: target,
                                 hours: hours, amount: amount, entries: entries, pendingSeconds: pending)
        }
    }

    /// Kein abrechenbarer Kunde: Stunden direkt aus den erkannten Blöcken dieses Monats, nach Projekt gruppiert.
    static func unbilled(_ c: ClientCfg, store: BlockStore) -> ClientSummary {
        let monthStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        var grouped: [String: Double] = [:]
        var total = 0.0
        for b in store.blocks where b.client == c.name && b.start >= monthStart {
            grouped[b.project, default: 0] += b.seconds / 60
            total += b.seconds
        }
        let entries = grouped.map { Entry(project: $0.key, minutes: $0.value) }.sorted { $0.minutes > $1.minutes }
        return ClientSummary(name: c.name, color: Palette.named(c.color), rate: 0, target: nil,
                             hours: (total / 3600 * 100).rounded() / 100, amount: 0, entries: entries, pendingSeconds: 0, billable: false)
    }
}
