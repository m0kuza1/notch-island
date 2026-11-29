import Foundation
import SwiftUI

struct ClientCfg: Codable, Hashable {
    let name: String
    /// Ordnername im Datenordner, Standard: der Name
    var folder: String? = nil
    var color: String = "gray"
    /// Stundensatz in Euro (für die Monatssumme)
    var hourly_rate: Double? = nil
    /// Optionales Stundenziel pro Monat (Fortschrittsbalken)
    var monthly_hours_target: Double? = nil
    /// false = kein abrechenbarer Kunde (z. B. eigenes Projekt): Stunden aus der Erkennung, kein Geld, kein Übernehmen
    var billable: Bool? = nil
    var isBillable: Bool { billable ?? true }
    var dir: String { folder ?? name }
}

struct TrackingCfg: Codable {
    var sample_seconds: Double = 15
    var thinking_pause_minutes: Double = 10
    var idle_tail_minutes: Double = 3
    var other_app_grace_minutes: Double = 3
    var min_block_minutes: Double = 2
    var round_to_minutes: Double = 15
}

struct AppConfig: Codable {
    var clients: [ClientCfg]
    var resolve_projects: [String: String]
    var path_keywords: [String: String]
    var priority: [String]?
    var tracking: TrackingCfg

    /// Liest config.json aus dem Datenordner. Gibt es noch keine, wird die Beispiel-Konfiguration dorthin kopiert.
    static func load() -> AppConfig {
        let url = Paths.config
        if !FileManager.default.fileExists(atPath: url.path), let ex = Paths.exampleConfig {
            try? FileManager.default.copyItem(at: ex, to: url)
        }
        if let d = try? Data(contentsOf: url) {
            do { return try JSONDecoder().decode(AppConfig.self, from: d) }
            catch { NSLog("NotchIsland: config.json fehlerhaft: \(error)") }
        }
        return AppConfig(clients: [], resolve_projects: [:], path_keywords: [:], priority: nil, tracking: TrackingCfg())
    }

    func client(named n: String) -> ClientCfg? { clients.first { $0.name == n } }
    func isBillable(_ n: String) -> Bool { client(named: n)?.isBillable ?? true }

    /// Kunde aus einem Dateipfad oder Namen. Kunden in `priority` gewinnen,
    /// wenn mehrere Stichwörter passen (z. B. ein Unterprojekt im Ordner eines anderen Kunden).
    func clientFor(text: String) -> String? {
        var hits: [String] = []
        for (kw, c) in path_keywords where text.range(of: kw, options: .caseInsensitive) != nil { hits.append(c) }
        if hits.isEmpty { return nil }
        for p in priority ?? [] where hits.contains(p) { return p }
        return hits.first
    }
}

enum Paths {
    /// Ordner, den man beim ersten Start wählt. Dort liegen config.json und je Kunde ein Unterordner.
    /// Per Umgebung NOTCH_DATA_DIR überschreibbar (Tests).
    static let dataFolderKey = "dataFolder"
    static var chosenRoot: URL? {
        if let e = ProcessInfo.processInfo.environment["NOTCH_DATA_DIR"] { return URL(fileURLWithPath: e) }
        return UserDefaults.standard.string(forKey: dataFolderKey).map { URL(fileURLWithPath: $0) }
    }
    static var root: URL {
        let u = chosenRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Notch Island")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var config: URL { root.appendingPathComponent("config.json") }
    /// Je Kunde ein Ordner mit tracking-data.json (übernommene Zeiten) und auto-zeiten.json (erkannte Blöcke)
    static var work: URL {
        if let e = ProcessInfo.processInfo.environment["NOTCH_WORK_ROOT"] { return URL(fileURLWithPath: e) }
        return root.appendingPathComponent("Kunden")
    }
    /// Interne Dateien der App (Zuordnungen, Blöcke ohne Kunde)
    static var data: URL {
        let u = root.appendingPathComponent(".notch")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Briefkasten für Meldungen anderer Programme. Fester Ort, damit Helfer ihn ohne Einstellungen finden.
    static var inbox: URL {
        if let e = ProcessInfo.processInfo.environment["NOTCH_NOTES"] { return URL(fileURLWithPath: e) }
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Notch Island")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.appendingPathComponent("meldungen.jsonl")
    }
    /// Python-Helfer: im App-Paket (Contents/Resources/helpers), beim Entwickeln im Repo
    static var helpers: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("helpers"), FileManager.default.fileExists(atPath: r.path) { return r }
        return repo.appendingPathComponent("helpers")
    }
    static var exampleConfig: URL? {
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("config.example.json"), repo.appendingPathComponent("config.example.json")]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    /// Repo-Ordner (für `swift run` und Tests)
    static var repo: URL {
        if let e = ProcessInfo.processInfo.environment["NOTCH_APP_ROOT"] { return URL(fileURLWithPath: e) }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }
    static func clientDir(_ c: ClientCfg) -> URL { work.appendingPathComponent(c.dir) }
    static func trackingFile(_ c: ClientCfg) -> URL { clientDir(c).appendingPathComponent("tracking-data.json") }
    static func autoFile(_ c: ClientCfg?) -> URL {
        if let c = c { return clientDir(c).appendingPathComponent("auto-zeiten.json") }
        return data.appendingPathComponent("auto-zeiten-unklar.json")
    }
}

// Apple-Systemfarben im dunklen Modus
enum Palette {
    static let green = Color(red: 48/255, green: 209/255, blue: 88/255)
    static let orange = Color(red: 1, green: 159/255, blue: 10/255)
    static let purple = Color(red: 191/255, green: 90/255, blue: 242/255)
    static let blue = Color(red: 10/255, green: 132/255, blue: 1)
    static let red = Color(red: 1, green: 69/255, blue: 58/255)
    static let teal = Color(red: 100/255, green: 210/255, blue: 1)
    static let indigo = Color(red: 94/255, green: 92/255, blue: 230/255)
    static let pink = Color(red: 1, green: 55/255, blue: 95/255)
    static let gray = Color(red: 142/255, green: 142/255, blue: 147/255)
    static let fg = Color(red: 245/255, green: 245/255, blue: 247/255)
    static let fg2 = Color(red: 235/255, green: 235/255, blue: 245/255).opacity(0.62)
    static let fg3 = Color(red: 235/255, green: 235/255, blue: 245/255).opacity(0.34)
    static let fill = Color.white.opacity(0.07)
    static let fill2 = Color.white.opacity(0.12)
    static let sep = Color.white.opacity(0.08)

    static func named(_ n: String) -> Color {
        switch n {
        case "green": return green
        case "orange": return orange
        case "purple": return purple
        case "blue": return blue
        case "red": return red
        case "teal": return teal
        case "indigo": return indigo
        case "pink": return pink
        default: return gray
        }
    }
}

enum Fmt {
    static func hours(_ h: Double) -> String {
        let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.maximumFractionDigits = 2; f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: (h * 100).rounded() / 100)) ?? "\(h)"
    }
    /// Betrag oder, wenn zensiert, Punkte statt Zahl.
    static func euro(_ e: Double, hidden: Bool) -> String { hidden ? "•••• €" : euro(e) }
    static func euro(_ e: Double) -> String {
        let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal
        let whole = abs(e - e.rounded()) < 0.005
        f.minimumFractionDigits = whole ? 0 : 2; f.maximumFractionDigits = whole ? 0 : 2
        return (f.string(from: NSNumber(value: e)) ?? "\(e)") + " €"
    }
    static func hm(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded(.down))
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }
    static func hms(_ seconds: Double) -> String {
        let s = Int(seconds)
        return "\(s / 3600):" + String(format: "%02d:%02d", (s / 60) % 60, s % 60)
    }
    static func monthKey(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "yyyy-MM"; return f.string(from: d)
    }
    static func monthName(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "LLLL"; return f.string(from: d)
    }
    static func dayMonth(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "d. MMM"; return f.string(from: d)
    }
}
