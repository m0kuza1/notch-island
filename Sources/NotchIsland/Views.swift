import AppKit
import SwiftUI

// MARK: - Form der Insel

/// Schwarze Fläche, die aus der Notch wächst: unten runde Ecken, oben weich nach außen gebogen.
struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let e = max(0, min(ear, w / 4, h / 2))
        let rad = max(0, min(radius, (w - 2 * e) / 2, h - e))
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: e, y: e), control: CGPoint(x: e, y: 0))
        p.addLine(to: CGPoint(x: e, y: h - rad))
        p.addArc(tangent1End: CGPoint(x: e, y: h), tangent2End: CGPoint(x: e + rad, y: h), radius: rad)
        p.addLine(to: CGPoint(x: w - e - rad, y: h))
        p.addArc(tangent1End: CGPoint(x: w - e, y: h), tangent2End: CGPoint(x: w - e, y: h - rad), radius: rad)
        p.addLine(to: CGPoint(x: w - e, y: e))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - e, y: 0))
        p.closeSubpath()
        return p
    }
}

/// Inhalte „materialisieren“ statt nur einzublenden: Unschärfe, Größe und Deckkraft zugleich.
struct Materialize: ViewModifier {
    let a: Double
    func body(content: Content) -> some View {
        content.blur(radius: 7 * a).opacity(1 - a).scaleEffect(1 - 0.07 * a, anchor: .top)
    }
}
extension AnyTransition {
    static var materialize: AnyTransition { .modifier(active: Materialize(a: 1), identity: Materialize(a: 0)) }
}

struct SizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    // Geschwister ohne eigenen Wert liefern .zero: die dürfen die gemessene Inselgröße nicht überschreiben
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let n = nextValue()
        if n != .zero { value = n }
    }
}
struct PageHeightKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue()) { $1 } }
}

// MARK: - Bausteine

enum Typo {
    static func big(_ s: CGFloat = 34) -> Font { .system(size: s, weight: .semibold, design: .rounded) }
    static let label = Font.system(size: 11, weight: .medium)
    static let body = Font.system(size: 13)
    static let h2 = Font.system(size: 15, weight: .semibold)
}

struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct Pill: View {
    let title: String
    var primary = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Palette.fg)
                .padding(.horizontal, 13).frame(height: 28)
                .background(Capsule().fill(primary ? Palette.blue.opacity(hover ? 0.88 : 1) : (hover ? Color.white.opacity(0.18) : Palette.fill2)))
        }
        .buttonStyle(PressStyle()).onHover { hover = $0 }
    }
}

struct Tag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.fg3)
            .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Palette.fill))
    }
}

struct Dot: View {
    let color: Color
    var size: CGFloat = 8
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

struct Meter: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(color).frame(width: max(0, g.size.width * min(1, value)))
            }
        }.frame(height: 4)
    }
}

struct Label2: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(Typo.label).foregroundStyle(Palette.fg2) }
}

struct LiveTimer: View {
    let start: Date
    var size: CGFloat = 26
    var color: Color = Palette.green
    /// Pause: Zeit bleibt beim letzten aktiven Moment stehen
    var frozenAt: Date? = nil
    /// Geschlossene Insel: Ziffern rollen nur beim Minutenwechsel, Sekunden springen ohne Animation.
    /// Eine Feder jede Sekunde hält die Insel dauernd am Zeichnen (gemessen ~7 % CPU statt ~0,1 %).
    var compact = false
    @ObservedObject private var power = PowerState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let f = frozenAt {
            label(max(0, f.timeIntervalSince(start)), color: Palette.fg3, roll: false)
        } else if !power.visible {
            // Nicht zu sehen (Bildschirm aus, verdeckt): kein Takt, beim Wiedererscheinen frisch berechnet
            label(max(0, Date().timeIntervalSince(start)), color: color, roll: false)
        } else {
            // Takt an der Startzeit ausgerichtet: genau ein Neuzeichnen pro Sekundenwechsel
            TimelineView(.periodic(from: start, by: 1)) { ctx in
                label(max(0, ctx.date.timeIntervalSince(start)), color: color, roll: !power.lowPower && !reduceMotion)
            }
        }
    }

    private func label(_ s: TimeInterval, color: Color, roll: Bool) -> some View {
        Text(Fmt.hms(s))
            .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(color)
            .contentTransition(.numericText(value: s))
            .animation(roll ? .spring(response: 0.4, dampingFraction: 0.9) : nil, value: compact ? Int(s) / 60 : Int(s))
    }
}

/// Scroll-Bereich, beim Bild-Export als normale Liste (ImageRenderer zeichnet ScrollView nicht).
struct Scroller<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        if RenderFlag.active { Color.clear.overlay(alignment: .top) { VStack(spacing: 0) { content() }.fixedSize(horizontal: false, vertical: true) }.clipShape(Rectangle()) }
        else { ScrollView(.vertical, showsIndicators: false) { content() } }
    }
}
enum RenderFlag { static var active = false }

// MARK: - Wurzel

struct IslandRoot: View {
    @ObservedObject var m: IslandModel

    private var shape: (w: CGFloat, minH: CGFloat, ear: CGFloat, rad: CGFloat, shadow: Double) {
        let p = m.prox
        if m.open { return (m.openW, m.notchH, 11, 26, 1) }
        if m.note != nil { return (m.noteW + 16 * p, m.notchH + 56 + 3 * p, 9, 22, 0.75) }
        return (m.compactW + 34 * p, m.notchH + 5 * p, 5 * p, 10 + 4 * p, Double(p) * 0.45)
    }

    var body: some View {
        let s = shape
        VStack(spacing: 10) {
            ZStack(alignment: .top) {
                if m.open {
                    OpenContent(m: m).transition(.materialize)
                } else if let n = m.note {
                    NoteContent(note: n, width: m.noteW, notchH: m.notchH).transition(.materialize)
                } else {
                    CompactContent(m: m).transition(.opacity)
                }
            }
            .frame(width: s.w, alignment: .top)
            .frame(minHeight: s.minH, alignment: .top)
            .padding(.horizontal, s.ear)
            .clipShape(NotchShape(ear: s.ear, radius: s.rad))
            .background(
                NotchShape(ear: s.ear, radius: s.rad).fill(Color.black)
                    .shadow(color: .black.opacity(0.18 + 0.42 * s.shadow), radius: 9 + 21 * s.shadow, y: 6 + 18 * s.shadow)
            )
            .contentShape(NotchShape(ear: s.ear, radius: s.rad))
            .background(GeometryReader { g in Color.clear.preference(key: SizeKey.self, value: g.size) })
            .contextMenu {
                Button("Daten neu laden") { m.refresh() }
                Button("After Effects erlauben (Bedienungshilfen)") { _ = AEReader.trusted(prompt: true) }
                Button(m.hideMoney ? "Beträge zeigen" : "Beträge zensieren") { m.hideMoney.toggle() }
                Divider()
                Button("Datenordner öffnen") { m.openDataFolder() }
                Button("Datenordner wechseln …") { DataFolder.change() }
                Button(LoginItem.enabled ? "Nicht mehr bei Anmeldung starten" : "Bei Anmeldung starten") { LoginItem.toggle() }
                Divider()
                Button("Notch Island beenden") { NSApp.terminate(nil) }
            }

            if let t = m.toast {
                Text(t).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Palette.fg)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Color(white: 0.12).opacity(0.94)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.08)))
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(SizeKey.self) { s in
            m.islandSize = s
            if ProcessInfo.processInfo.environment["NOTCH_DEBUG"] != nil { FileHandle.standardError.write(Data("Inselgröße \(Int(s.width)) x \(Int(s.height))\n".utf8)) }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct CompactContent: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        HStack(spacing: 7) {
            if let b = m.live {
                let dot = m.livePaused ? Palette.fg3 : (m.liveRendering ? Palette.orange : Palette.green)
                // Erst wächst die Insel, kurz danach erscheint der Inhalt
                Circle().fill(dot).frame(width: 7, height: 7)
                    .shadow(color: dot.opacity(m.livePaused ? 0 : 0.7), radius: 4)
                    .transition(.materialize.animation(Springs.note.delay(0.1)))
                AppLogoView(app: b.app, size: 18).saturation(m.livePaused ? 0 : 1).opacity(m.livePaused ? 0.6 : 1)
                    .transition(.materialize.animation(Springs.note.delay(0.12)))
                Spacer(minLength: 0)
                LiveTimer(start: b.start, size: 12.5, frozenAt: m.livePaused ? b.end : nil, compact: true)
                    .transition(.materialize.animation(Springs.note.delay(0.14)))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: m.notchH)
    }
}

struct NoteContent: View {
    let note: Note
    let width: CGFloat
    let notchH: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchH)
            HStack(spacing: 12) {
                if let app = note.app, let img = AppLogo.image(app, pt: 36) {
                    // Logo des Programms, kleines Abzeichen zeigt die Art der Meldung
                    Image(nsImage: img).resizable().frame(width: 36, height: 36)
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(note.color).frame(width: 15, height: 15)
                                .overlay(Image(systemName: note.symbol).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.white))
                                .overlay(Circle().stroke(Color.black, lineWidth: 2))
                                .offset(x: 3, y: 3)
                        }
                } else {
                    Circle().fill(note.color).frame(width: 34, height: 34)
                        .overlay(Image(systemName: note.symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(.white))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(note.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Palette.fg)
                    Text(note.text).font(.system(size: 12)).foregroundStyle(Palette.fg2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("jetzt").font(.system(size: 11)).foregroundStyle(Palette.fg3).frame(maxHeight: .infinity, alignment: .top).padding(.top, 2)
            }
            .padding(.horizontal, 18).padding(.bottom, 10)
            .frame(height: 56)
        }
        .frame(width: width)
    }
}

// MARK: - Geöffnet

struct OpenContent: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        VStack(spacing: 0) {
            TopBand(m: m)
            switch m.panel {
            case .pages: PagesContainer(m: m)
            case .detail(let name): DetailView(m: m, name: name).transition(.materialize)
            case .take: TakeView(m: m).transition(.materialize)
            }
        }
        .frame(width: m.openW)
    }
}

struct TopBand: View {
    @ObservedObject var m: IslandModel
    private let icons = ["chart.bar.fill", "timer", "flame.fill"]
    private let names = ["Kunden", "Projekte", "Hitze"]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<icons.count, id: \.self) { i in
                let on = m.panel == .pages && m.page == i
                Button { m.goTo(page: i) } label: {
                    Image(systemName: icons[i]).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(on ? Palette.fg : Palette.fg2)
                        .frame(width: 30, height: 24)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Palette.fill2 : .clear))
                }
                .buttonStyle(PressStyle(scale: 0.9)).help(names[i])
            }
            Spacer()
            if !m.openBlocks.isEmpty {
                Button { m.startTake() } label: {
                    HStack(spacing: 5) {
                        Dot(color: Palette.green, size: 6)
                        Text("\(m.openBlocks.count) erkannt").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.green)
                    }
                    .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(Palette.green.opacity(0.14)))
                }.buttonStyle(PressStyle())
            }
            Text("⌃⌥ Leertaste").font(.system(size: 11)).foregroundStyle(Palette.fg3)
        }
        .padding(.horizontal, 14)
        .frame(height: m.notchH)
    }
}

struct PagesContainer: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            page(0) { ClientsPage(m: m) }
            page(1) { ProjectsPage(m: m) }
            page(2) { HeatPage(m: m) }
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(width: m.openW, alignment: .leading)
        .offset(x: -CGFloat(m.page) * m.openW + m.dragOffset)
        .frame(width: m.openW, height: m.pageHeights[m.page] ?? 220, alignment: .topLeading)
        .clipped()
        .onPreferenceChange(PageHeightKey.self) { h in
            if h != m.pageHeights { m.pageHeights.merge(h) { $1 } }
        }
    }

    /// Gebaut wird nur die sichtbare Seite, nach der Öffnen-Feder auch ihre Nachbarn (zum Wischen).
    /// Alle Seiten auf einmal kosteten beim Öffnen ~60 ms am Stück: die Insel ruckelte.
    @ViewBuilder func page<V: View>(_ i: Int, @ViewBuilder _ content: () -> V) -> some View {
        if abs(i - m.page) <= (m.pagesWarm ? 1 : 0) {
            content()
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
                .frame(width: m.openW, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in Color.clear.preference(key: PageHeightKey.self, value: [i: g.size.height]) })
        } else {
            Color.clear.frame(width: m.openW, height: 1)
        }
    }
}

// MARK: Seite 1: Kunden

struct ClientsPage: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        let total = m.clients.reduce(0) { $0 + $1.hours }
        let amount = m.clients.reduce(0) { $0 + $1.amount }
        let scale = max(30, m.clients.map(\.hours).max() ?? 0)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Label2(Fmt.monthName())
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Fmt.hours(total)).font(Typo.big()).monospacedDigit().contentTransition(.numericText(value: total))
                        Text("h").font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.fg2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 6) {
                        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { m.hideMoney.toggle() } } label: {
                            Image(systemName: m.hideMoney ? "eye.slash" : "eye")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.fg3)
                                .frame(width: 22, height: 22).contentShape(Rectangle())
                        }.buttonStyle(PressStyle()).help(m.hideMoney ? "Beträge zeigen" : "Beträge zensieren")
                        Text(Fmt.euro(amount, hidden: m.hideMoney)).font(Typo.big(20)).monospacedDigit()
                            .contentTransition(m.hideMoney ? .opacity : .numericText(value: amount))
                    }
                    Label2("Stand \(Fmt.dayMonth())")
                }
            }
            .foregroundStyle(Palette.fg)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(4, max(1, m.clients.count))), spacing: 8) {
                ForEach(m.clients) { c in ClientCard(c: c, scale: scale, hide: m.hideMoney) { m.show(.detail(c.name)) } }
            }
        }
    }
}

struct ClientCard: View {
    let c: ClientSummary
    let scale: Double
    var hide = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Dot(color: c.color)
                    Text(c.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.fg3)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Fmt.hours(c.hours)).font(Typo.big(26)).monospacedDigit().contentTransition(.numericText(value: c.hours))
                    Text("h").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.fg2)
                    if c.pendingSeconds >= 60 {
                        Text("+\(Fmt.hm(c.pendingSeconds))").font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Palette.green).padding(.leading, 4).help("automatisch erkannt, noch nicht übernommen")
                    }
                }
                HStack {
                    if c.billable {
                        Text(Fmt.euro(c.amount, hidden: hide))
                        Spacer(minLength: 0)
                        Text(c.target.map { "Ziel \(Fmt.hours($0)) h" } ?? (hide ? "•• €/h" : "\(Fmt.hours(c.rate)) €/h"))
                    } else {
                        Text("intern")
                        Spacer(minLength: 0)
                    }
                }
                .font(.system(size: 12)).foregroundStyle(Palette.fg2).monospacedDigit()
                Meter(value: c.hours / scale, color: c.color)
            }
            .foregroundStyle(Palette.fg)
            .padding(.horizontal, 13).padding(.top, 12).padding(.bottom, 13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover ? Palette.fill2 : Palette.fill))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(PressStyle(scale: 0.97)).onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

// MARK: Seite 2: Projekte

struct ProjectsPage: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        let done = m.today.filter { $0.id != m.live?.id }
        let dayStart = Calendar.current.startOfDay(for: Date())
        let todayTotal = done.reduce(0) { $0 + $1.seconds } + (m.live.map { Date().timeIntervalSince(max($0.start, dayStart)) } ?? 0)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gerade").font(Typo.h2)
                Spacer()
                if !m.aeTrusted {
                    Button { _ = AEReader.trusted(prompt: true) } label: { Tag(text: "After Effects erlauben") }.buttonStyle(PressStyle())
                }
            }
            if let b = m.live {
                HStack(spacing: 12) {
                    AppLogoView(app: b.app, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.project).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        HStack(spacing: 6) {
                            Dot(color: m.color(for: b.client), size: 7)
                            Text("\(b.client.isEmpty ? "Kunde noch offen" : b.client) · \(b.app)").font(.system(size: 12)).foregroundStyle(Palette.fg2).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        LiveTimer(start: b.start, frozenAt: m.livePaused ? b.end : nil)
                        if m.livePaused { Text("Pause · nicht im Programm").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.fg3) }
                        else if m.liveRendering { Text("rendert").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.orange) }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.fill))
            } else {
                Text("Gerade läuft nichts. Sobald du in Resolve oder After Effects an einem Projekt arbeitest, läuft die Zeit hier mit.")
                    .font(Typo.body).foregroundStyle(Palette.fg2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.fill))
            }
            if !done.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(done.prefix(4).enumerated()), id: \.element.id) { i, b in
                        HStack(spacing: 10) {
                            Dot(color: m.color(for: b.client))
                            Text(b.project).font(Typo.body).lineLimit(1)
                            Spacer(minLength: 6)
                            AppLogoView(app: b.app, size: 16).help(b.app)
                            if b.status == "übernommen" { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.fg3) }
                            Text(Fmt.hm(b.seconds)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Palette.sep).frame(height: 1) } }
                    }
                }
            }
            HStack {
                Text("Heute erkannt \(Fmt.hm(todayTotal)) h · \(m.openBlocks.count) noch nicht übernommen")
                    .font(.system(size: 12)).foregroundStyle(Palette.fg2).monospacedDigit()
                Spacer()
                Pill(title: "Übernehmen", primary: true) { m.startTake() }
            }
        }
        .foregroundStyle(Palette.fg)
    }
}

// MARK: Seite 3: Hitze

struct HeatPage: View {
    @ObservedObject var m: IslandModel
    @State private var expanded: Set<String> = []
    @State private var armed: String? = nil

    var body: some View {
        let list = (m.heat ?? []).prefix(30)
        let maxW = max(0.5, list.first?.watts ?? 0.5)
        let total = (m.heat ?? []).reduce(0) { $0 + $1.watts }
        let rows = list.reduce(0) { $0 + 1 + (expanded.contains($1.id) ? min(12, $1.procs.count) : 0) }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Hitze").font(Typo.h2)
                thermalPill
                Spacer()
                if m.heat != nil {
                    Text("zusammen \(HeatMonitor.watts(total))").font(.system(size: 12)).foregroundStyle(Palette.fg2).monospacedDigit()
                }
            }
            if m.heat == nil {
                Text("Misst …").font(Typo.body).foregroundStyle(Palette.fg2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.fill))
            } else {
                Scroller {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, g in
                            groupRow(g, maxW: maxW)
                                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Palette.sep).frame(height: 1) } }
                            if expanded.contains(g.id) {
                                ForEach(g.procs.prefix(12)) { p in procRow(p, maxW: maxW) }
                            }
                        }
                    }
                }
                .frame(height: min(300, CGFloat(max(1, rows)) * 44))
            }
            Text("✕ und dann Beenden tippen. Programme fragen vorher nach Speichern, wie bei ⌘Q.")
                .font(.system(size: 12)).foregroundStyle(Palette.fg2)
        }
        .foregroundStyle(Palette.fg)
    }

    @ViewBuilder var thermalPill: some View {
        let (t, ns) = HeatMonitor.thermalLabel(m.thermal)
        let c = Color(nsColor: ns)
        HStack(spacing: 6) { Dot(color: c, size: 6); Text(t).font(.system(size: 12, weight: .semibold)) }
            .foregroundStyle(c).padding(.leading, 7).padding(.trailing, 9).padding(.vertical, 3)
            .background(Capsule().fill(c.opacity(0.14)))
    }

    func level(_ w: Double) -> Color { w >= 1 ? Palette.red : (w >= 0.25 ? Palette.orange : Palette.green) }

    func groupRow(_ g: HeatGroup, maxW: Double) -> some View {
        let multi = g.procs.count > 1
        let open = expanded.contains(g.id)
        return HStack(spacing: 10) {
            Button {
                guard multi else { return }
                withAnimation(Springs.neutral) { if open { expanded.remove(g.id) } else { expanded.insert(g.id) } }
            } label: {
                HStack(spacing: 10) {
                    HeatIcon(path: g.appPath, cli: g.id.hasPrefix("pid:") || g.id == "claude-code")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(g.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if multi { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.fg3) }
                        }
                        Text(g.detail).font(.system(size: 11)).foregroundStyle(Palette.fg3).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.99))
            values(watts: g.watts, cpu: g.cpu, maxW: maxW)
            quitControl(key: g.id, killable: g.killable, isSelf: g.isSelf) { m.quit(g) }
        }
        .padding(.vertical, 7)
    }

    func procRow(_ p: HeatProc, maxW: Double) -> some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 22, height: 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).font(.system(size: 12.5)).lineLimit(1)
                if !p.detail.isEmpty { Text(p.detail).font(.system(size: 10.5)).foregroundStyle(Palette.fg3).lineLimit(1) }
            }
            Spacer(minLength: 8)
            values(watts: p.watts, cpu: p.cpu, maxW: maxW)
            quitControl(key: "pid:\(p.id)", killable: p.killable, isSelf: false) { m.quit(p) }
        }
        .padding(.vertical, 5)
    }

    func values(watts: Double, cpu: Double, maxW: Double) -> some View {
        HStack(spacing: 8) {
            Meter(value: watts / maxW, color: level(watts)).frame(width: 60)
            Text(HeatMonitor.watts(watts)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(width: 62, alignment: .trailing)
            Text("\(Int(cpu.rounded())) %").font(.system(size: 11)).foregroundStyle(Palette.fg3).monospacedDigit()
                .frame(width: 40, alignment: .trailing).help("Prozessorlast, 100 % = ein voller Kern")
        }
    }

    @ViewBuilder func quitControl(key: String, killable: Bool, isSelf: Bool, action: @escaping () -> Void) -> some View {
        let sent = m.heatQuit[key]
        Group {
            if isSelf {
                Tag(text: "Insel")
            } else if !killable {
                Tag(text: "System")
            } else if let t = sent, Date().timeIntervalSince(t) > 3 {
                smallPill("Sofort beenden", Palette.orange) { action() }
            } else if sent != nil {
                Tag(text: "beendet …")
            } else if armed == key {
                smallPill("Beenden", Palette.red) { armed = nil; action() }
            } else {
                Button {
                    withAnimation(Springs.neutral) { armed = key }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if armed == key { withAnimation(Springs.neutral) { armed = nil } } }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.fg2)
                        .frame(width: 22, height: 22).background(Circle().fill(Palette.fill2))
                }
                .buttonStyle(PressStyle(scale: 0.85)).help("Beenden")
            }
        }
        .frame(width: 96, alignment: .trailing)
    }

    func smallPill(_ t: String, _ c: Color, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(c))
        }.buttonStyle(PressStyle())
    }
}

/// Echte Programm-Logos (Claude, Codex, Resolve, After Effects, Antigravity) statt Ersatzsymbolen.
enum AppLogo {
    private static let ids: [String: [String]] = [
        "claude": ["com.anthropic.claudefordesktop"],
        "claude code": ["com.anthropic.claudefordesktop"],
        "codex": ["com.openai.codex"],
        "antigravity": ["com.google.antigravity"],
        "davinci resolve": ["com.blackmagic-design.DaVinciResolve", "com.blackmagic-design.DaVinciResolveLite"],
        "resolve": ["com.blackmagic-design.DaVinciResolve", "com.blackmagic-design.DaVinciResolveLite"],
        "after effects": ["com.adobe.AfterEffects", "com.adobe.AfterEffects.application", "com.adobe.AfterEffectsBeta.application"],
        "ae": ["com.adobe.AfterEffects", "com.adobe.AfterEffects.application", "com.adobe.AfterEffectsBeta.application"],
    ]
    private static var paths: [String: String] = [:]
    private static var missing: Set<String> = []

    static func path(_ name: String) -> String? {
        let k = name.lowercased().trimmingCharacters(in: .whitespaces)
        if let p = paths[k] { return p }
        if missing.contains(k) { return nil }
        var found: String? = nil
        for id in ids[k] ?? [] {
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { found = u.path; break }
        }
        if found == nil, k == "after effects" || k == "ae" {   // Versionen heißen je nach Jahr anders
            let apps = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
            for dir in apps.sorted().reversed() where dir.hasPrefix("Adobe After Effects") {
                let app = "/Applications/\(dir)/\(dir).app"
                if FileManager.default.fileExists(atPath: app) { found = app; break }
            }
        }
        if let f = found { paths[k] = f } else { missing.insert(k) }
        return found
    }
    static func image(_ name: String, pt: CGFloat) -> NSImage? { path(name).map { HeatIcon.icon($0, pt: pt) } }
}

/// Logo oder, falls das Programm nicht gefunden wird, das alte Symbol.
struct AppLogoView: View {
    let app: String
    let size: CGFloat
    var body: some View {
        if let img = AppLogo.image(app, pt: size) {
            Image(nsImage: img).resizable().frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Color(white: 0.13)).frame(width: size, height: size)
                .overlay(Image(systemName: app == "After Effects" ? "square.stack.3d.up.fill" : "film")
                    .font(.system(size: size * 0.48, weight: .bold)).foregroundStyle(app == "After Effects" ? Palette.purple : Palette.orange))
        }
    }
}

struct HeatIcon: View {
    let path: String?
    let cli: Bool
    var body: some View {
        if let p = path, !cli {
            Image(nsImage: HeatIcon.icon(p)).resizable().frame(width: 22, height: 22)
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.14)).frame(width: 22, height: 22)
                .overlay(Image(systemName: "terminal.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.fg2))
        }
    }
    private static var cache: [String: NSImage] = [:]
    static func icon(_ p: String, pt: CGFloat = 22) -> NSImage {
        let key = "\(p)#\(Int(pt))"
        if let i = cache[key] { return i }
        // Einmal klein vorrendern: das große Programmsymbol bei jedem Neuzeichnen zu skalieren kostet spürbar Prozessor
        let src = NSWorkspace.shared.icon(forFile: p)
        let px = Int(pt * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return src }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let i = NSImage(size: NSSize(width: pt, height: pt)); i.addRepresentation(rep)
        cache[key] = i; return i
    }
}

// MARK: - Kunde im Detail

struct DetailView: View {
    @ObservedObject var m: IslandModel
    let name: String
    @State private var hovered: Int? = nil
    private let ops: [Double] = [1, 0.74, 0.52, 0.86, 0.62, 0.44]

    var body: some View {
        let c = m.clients.first { $0.name == name }
        let color = c?.color ?? Palette.gray
        let entries = c?.entries ?? []
        let total = max(1, entries.reduce(0) { $0 + $1.minutes })
        let maxM = max(1, entries.map(\.minutes).max() ?? 1)
        var pending = m.openBlocks.filter { $0.client == name }
        if let l = m.live, l.client == name { pending.insert(l, at: 0) }
        let listH = min(236, CGFloat(entries.count) * 29 + CGFloat(pending.count) * 29 + (pending.isEmpty ? 22 : 50))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { m.show(.pages) } label: {
                    HStack(spacing: 2) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Kunden").font(.system(size: 13, weight: .medium)) }
                        .foregroundStyle(Palette.blue).padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(PressStyle())
                HStack(spacing: 8) { Dot(color: color); Text(name).font(Typo.h2) }
                Spacer()
                (Text("\(Fmt.hours(c?.hours ?? 0)) h").foregroundColor(Palette.fg) + Text((c?.billable ?? true) ? " · \(Fmt.euro(c?.amount ?? 0, hidden: m.hideMoney))" : " · intern").foregroundColor(Palette.fg2))
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            GeometryReader { g in
                let gaps = CGFloat(max(0, entries.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        Rectangle().fill(color)
                            .opacity(hovered == nil ? ops[i % ops.count] : (hovered == i ? 1 : 0.25))
                            .frame(width: max(2, (g.size.width - gaps) * e.minutes / total))
                    }
                }
            }
            .frame(height: 8).clipShape(RoundedRectangle(cornerRadius: 5))
            Scroller {
                VStack(alignment: .leading, spacing: 0) {
                    Label2("Eingetragen im \(Fmt.monthName()) · \(entries.count) Projekte").padding(.bottom, 4)
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        HStack(spacing: 10) {
                            Text(e.project).font(.system(size: 13)).lineLimit(1).help(e.project)
                            Spacer(minLength: 8)
                            Meter(value: e.minutes / maxM, color: color).frame(width: 70)
                            Text(Fmt.hm(e.minutes * 60)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                        }
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(hovered == i ? Palette.fill : .clear))
                        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovered = h ? i : (hovered == i ? nil : hovered) } }
                    }
                    if !pending.isEmpty {
                        Label2("Automatisch erkannt, noch nicht übernommen").padding(.top, 10).padding(.bottom, 4)
                        ForEach(pending) { b in
                            let isLive = b.id == m.live?.id
                            HStack(spacing: 10) {
                                Text(isLive ? "läuft" : Fmt.dayMonth(b.start)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.green)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 6).fill(Palette.green.opacity(0.14)))
                                Text(b.project).font(.system(size: 13)).lineLimit(1)
                                Spacer(minLength: 8)
                                AppLogoView(app: b.app, size: 16).help(b.app)
                                if isLive { LiveTimer(start: b.start, size: 13, color: Palette.fg) }
                                else { Text(Fmt.hm(b.seconds)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().frame(minWidth: 40, alignment: .trailing) }
                            }.padding(.vertical, 6)
                        }
                    }
                }
            }
            .frame(height: listH)
            HStack {
                Text("Zeiten in Stunden:Minuten").font(.system(size: 12)).foregroundStyle(Palette.fg2)
                Spacer()
                Pill(title: "Erkannte übernehmen", primary: true) { m.startTake() }
            }
        }
        .foregroundStyle(Palette.fg)
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 18)
        .frame(width: m.openW, alignment: .topLeading)
    }
}

// MARK: - Übernehmen

struct TakeView: View {
    @ObservedObject var m: IslandModel
    var body: some View {
        let ready = m.takeRows.filter { $0.include && !$0.client.isEmpty && $0.minutes > 0 }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Übernehmen").font(Typo.h2)
                Spacer()
                Tag(text: "gerundet auf \(Int(m.cfg.tracking.round_to_minutes)) Minuten")
            }
            if m.takeRows.isEmpty {
                Text("Nichts Neues erkannt. Alles, was automatisch erfasst wurde, ist schon übernommen.")
                    .font(Typo.body).foregroundStyle(Palette.fg2).padding(.vertical, 6)
            } else {
                Scroller {
                    VStack(spacing: 0) {
                        ForEach(Array(m.takeRows.enumerated()), id: \.element.id) { i, r in
                            HStack(spacing: 10) {
                                Button { m.toggle(r) } label: {
                                    Image(systemName: r.include ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                                        .foregroundStyle(r.include ? Palette.blue : Palette.fg3)
                                }.buttonStyle(PressStyle(scale: 0.85))
                                Button { m.cycleClient(r) } label: {
                                    HStack(spacing: 5) {
                                        Dot(color: r.client.isEmpty ? Palette.orange : m.color(for: r.client), size: 7)
                                        Text(r.client.isEmpty ? "Kunde wählen" : r.client).font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(r.client.isEmpty ? Palette.orange : Palette.fg)
                                    }
                                    .padding(.horizontal, 8).frame(height: 22)
                                    .background(Capsule().fill(Palette.fill2))
                                }.buttonStyle(PressStyle()).help("Klicken wechselt den Kunden")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.project).font(.system(size: 13)).lineLimit(1)
                                    Text("erkannt \(Fmt.hm(r.seconds)) h").font(.system(size: 11)).foregroundStyle(Palette.fg3).monospacedDigit()
                                }
                                Spacer(minLength: 6)
                                HStack(spacing: 4) {
                                    stepButton("minus") { m.adjust(r, by: -Int(m.cfg.tracking.round_to_minutes)) }
                                    Text(Fmt.hm(Double(r.minutes) * 60)).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                                        .contentTransition(.numericText(value: Double(r.minutes))).frame(width: 44)
                                    stepButton("plus") { m.adjust(r, by: Int(m.cfg.tracking.round_to_minutes)) }
                                }
                            }
                            .opacity(r.include ? 1 : 0.45)
                            .padding(.vertical, 7)
                            .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Palette.sep).frame(height: 1) } }
                        }
                    }
                }
                .frame(height: min(250, CGFloat(m.takeRows.count) * 47))
            }
            HStack {
                Text("Landet in der Abrechnung des jeweiligen Kunden.").font(.system(size: 12)).foregroundStyle(Palette.fg2)
                Spacer()
                Pill(title: "Abbrechen") { m.show(.pages) }
                Pill(title: m.busy ? "Speichert …" : "Eintragen (\(ready.count))", primary: true) { m.commitTake() }
                    .disabled(ready.isEmpty || m.busy).opacity(ready.isEmpty ? 0.5 : 1)
            }
        }
        .foregroundStyle(Palette.fg)
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 18)
        .frame(width: m.openW, alignment: .topLeading)
    }

    func stepButton(_ s: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: s).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.fg)
                .frame(width: 22, height: 22).background(Circle().fill(Palette.fill2))
        }.buttonStyle(PressStyle(scale: 0.85))
    }
}
