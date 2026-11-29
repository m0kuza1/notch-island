import AppKit
import Darwin

/// Ein einzelner Prozess in der Hitze-Liste.
struct HeatProc: Identifiable, Equatable {
    let id: Int32            // PID
    let name: String
    let detail: String
    let watts: Double
    let cpu: Double          // Prozent eines Kerns
    let killable: Bool
}

/// Eine Zeile der Hitze-Liste: ein Programm mit allen Helfern oder ein einzelner Befehl.
struct HeatGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let appPath: String?
    let procs: [HeatProc]
    let watts: Double
    let cpu: Double
    let killable: Bool
    let isSelf: Bool
}

/// Misst den Stromverbrauch je Prozess über libproc (Energiezähler des Kernels, wie die Aktivitätsanzeige).
/// Strom ist hier gleich Hitze: was viele Watt zieht, heizt den Mac auf. GPU-Last ist nicht enthalten.
final class HeatMonitor {
    private struct Raw { var cpu: UInt64; var nj: UInt64 }
    private var last: [Int32: Raw] = [:]
    private var lastTime: UInt64 = 0
    private var smooth: [Int32: Double] = [:]
    private var argCache: [Int32: String] = [:]
    private let timebase: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()
    private let me = getuid()
    private let ownPid = getpid()

    func reset() { last = [:]; lastTime = 0; smooth = [:] }

    /// Liefert die Liste seit dem letzten Aufruf. Der erste Aufruf nach reset() misst nur an und gibt nil zurück.
    func sample() -> [HeatGroup]? {
        var pids = [Int32](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        let now = mach_absolute_time()
        var cur: [Int32: Raw] = [:]
        for p in pids.prefix(max(0, n)) where p > 0 {
            var u = rusage_info_v6()
            let ok = withUnsafeMutablePointer(to: &u) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V6, $0) }
            }
            if ok == 0 { cur[p] = Raw(cpu: u.ri_user_time &+ u.ri_system_time, nj: u.ri_energy_nj) }
        }
        defer { last = cur; lastTime = now }
        guard lastTime > 0 else { return nil }
        let dt = Double(now &- lastTime) * timebase / 1e9
        guard dt > 0.2 else { return nil }
        argCache = argCache.filter { cur[$0.key] != nil }

        var procs: [(pid: Int32, path: String, watts: Double, cpu: Double, info: proc_bsdinfo?)] = []
        for (p, r) in cur {
            guard let o = last[p], r.cpu >= o.cpu, r.nj >= o.nj else { continue }
            let w = Double(r.nj - o.nj) / 1e9 / dt
            let c = Double(r.cpu - o.cpu) * timebase / 1e9 / dt * 100
            let s = 0.5 * w + 0.5 * (smooth[p] ?? w)
            smooth[p] = s
            guard s >= 0.003 || c >= 0.5 else { continue }
            procs.append((p, Self.path(p), s, c, Self.bsdInfo(p)))
        }
        smooth = smooth.filter { cur[$0.key] != nil }

        var groups: [String: [HeatProc]] = [:]
        var meta: [String: (name: String, appPath: String?, oldest: Date?, sys: Bool, isSelf: Bool)] = [:]
        for q in procs {
            let own = q.info.map { $0.pbi_uid == me } ?? false
            let sys = !own || Self.isSystemPath(q.path)
            let start = q.info.map { Date(timeIntervalSince1970: TimeInterval($0.pbi_start_tvsec)) }
            let isSelf = q.pid == ownPid
            let base = (q.path as NSString).lastPathComponent
            if let app = Self.outerApp(q.path) {
                let cc = app.contains("/claude-code/")
                let key = cc ? "claude-code" : app
                let name = cc ? "Claude Code" : ((app as NSString).lastPathComponent as NSString).deletingPathExtension
                let detail: String
                if cc {
                    let dir = Self.cwd(q.pid).map { ($0 as NSString).lastPathComponent } ?? ""
                    detail = (dir.isEmpty ? "Sitzung" : "Sitzung in \(dir)") + (start.map { " · " + Self.age($0) } ?? "")
                } else {
                    detail = start.map { Self.age($0) } ?? ""
                }
                groups[key, default: []].append(HeatProc(id: q.pid, name: cc ? "claude" : base, detail: detail, watts: q.watts, cpu: q.cpu, killable: !sys && !isSelf))
                var m = meta[key] ?? (name, cc ? nil : app, start, sys, isSelf)
                if let s = start, s < (m.oldest ?? .distantFuture) { m.oldest = s }
                m.sys = m.sys && sys; m.isSelf = m.isSelf || isSelf
                meta[key] = m
            } else {
                let key = "pid:\(q.pid)"
                var parts: [String] = []
                if let s = script(q.pid) { parts.append(s) }
                if let pp = q.info?.pbi_ppid, Self.path(Int32(pp)).contains("/claude-code/") { parts.append("von Claude Code") }
                if let s = start { parts.append(Self.age(s)) }
                groups[key] = [HeatProc(id: q.pid, name: isSelf ? "Notch Island" : base, detail: parts.joined(separator: " · "), watts: q.watts, cpu: q.cpu, killable: !sys && !isSelf)]
                meta[key] = (isSelf ? "Notch Island" : base, nil, start, sys, isSelf)
            }
        }

        var out: [HeatGroup] = []
        for (key, ps) in groups {
            guard let m = meta[key] else { continue }
            let sorted = ps.sorted { $0.watts > $1.watts }
            let w = ps.reduce(0) { $0 + $1.watts }, c = ps.reduce(0) { $0 + $1.cpu }
            let detail: String
            if key == "claude-code" { detail = ps.count == 1 ? "1 Sitzung aktiv" : "\(ps.count) Sitzungen aktiv" + (m.oldest.map { ", älteste \(Self.age($0))" } ?? "") }
            else if key.hasPrefix("pid:") { detail = sorted.first?.detail ?? "" }
            else { detail = (ps.count > 1 ? "\(ps.count) Prozesse" : "1 Prozess") + (m.oldest.map { " · " + Self.age($0) } ?? "") }
            out.append(HeatGroup(id: key, name: m.name, detail: detail, appPath: m.appPath, procs: sorted, watts: w, cpu: c,
                                 killable: !m.sys && !m.isSelf, isSelf: m.isSelf))
        }
        return out.sorted { $0.watts != $1.watts ? $0.watts > $1.watts : $0.cpu > $1.cpu }
    }

    // MARK: Beenden

    /// Programme bekommen ein normales Beenden (wie ⌘Q, fragt nach Speichern), Befehle ein SIGTERM. `force` beendet sofort.
    static func quit(_ g: HeatGroup, force: Bool) {
        if let path = g.appPath, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL.path == path }) {
            _ = force ? app.forceTerminate() : app.terminate()
            return
        }
        for p in g.procs where p.killable { kill(p.id, force ? SIGKILL : SIGTERM) }
    }

    static func quit(_ p: HeatProc, force: Bool) {
        guard p.killable else { return }
        if let app = NSRunningApplication(processIdentifier: p.id) { _ = force ? app.forceTerminate() : app.terminate(); return }
        kill(p.id, force ? SIGKILL : SIGTERM)
    }

    static func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    // MARK: Hilfen

    static func path(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var i = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, size) == size ? i : nil
    }

    static func cwd(_ pid: Int32) -> String? {
        var v = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, size) == size else { return nil }
        let s = withUnsafePointer(to: &v.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
        return s.isEmpty ? nil : s
    }

    /// Äußerstes .app-Bündel im Pfad, damit Helfer beim Programm landen.
    static func outerApp(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    static func isSystemPath(_ p: String) -> Bool {
        p.isEmpty || ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { p.hasPrefix($0) }
    }

    /// Kurzer Hinweis, was ein Befehl tut: das erste Skript in den Argumenten.
    private func script(_ pid: Int32) -> String? {
        if let c = argCache[pid] { return c.isEmpty ? nil : c }
        let args = Self.args(pid)
        var hit = ""
        let exts = [".py", ".sh", ".js", ".mjs", ".ts", ".rb", ".swift"]
        outer: for a in args.dropFirst() {
            for tok in a.split(whereSeparator: { " ;'\"$()=|&".contains($0) }) {
                let t = String(tok)
                if t.contains("shell-snapshots") || t.contains("snapshot-zsh") { continue }
                if exts.contains(where: { t.hasSuffix($0) }) { hit = (t as NSString).lastPathComponent; break outer }
            }
        }
        if hit.isEmpty, args.count > 1, let a = args.last, !a.hasPrefix("-") { hit = String(((a as NSString).lastPathComponent).prefix(40)) }
        argCache[pid] = hit
        return hit.isEmpty ? nil : hit
    }

    static func args(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }      // Programmpfad
        while i < size && buf[i] == 0 { i += 1 }      // Auffüllung
        var out: [String] = []
        while i < size && out.count < argc {
            let s = i
            while i < size && buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[s..<i], as: UTF8.self))
            i += 1
        }
        return out
    }

    static func age(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "seit \(max(1, Int(s / 60))) Min" }
        if s < 86400 { return "seit \(Int(s / 3600)) Std" }
        let t = Int(s / 86400)
        return t == 1 ? "seit 1 Tag" : "seit \(t) Tagen"
    }

    static func watts(_ w: Double) -> String {
        if w < 0.01 { return "< 0,01 W" }
        let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE")
        f.minimumFractionDigits = w < 10 ? 2 : 1; f.maximumFractionDigits = f.minimumFractionDigits
        return (f.string(from: NSNumber(value: w)) ?? "\(w)") + " W"
    }

    static func thermalLabel(_ t: ProcessInfo.ThermalState) -> (String, NSColor) {
        switch t {
        case .nominal: return ("Mac kühl", .systemGreen)
        case .fair: return ("Mac warm", .systemYellow)
        case .serious: return ("Mac heiß, wird gebremst", .systemOrange)
        case .critical: return ("Mac kritisch heiß", .systemRed)
        @unknown default: return ("Temperatur unbekannt", .systemGray)
        }
    }
}
