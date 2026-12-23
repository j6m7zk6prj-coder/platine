import SwiftUI

// MARK: Paroles façon Apple Music, portées d'AMLL (Apple Music-like Lyrics)
//
// Valeurs reprises du code d'AMLL (packages/core) :
// - défilement vertical : ressort masse 0,9 ; raideur 170 → 220 selon l'écart entre deux lignes,
//   amortissement = √raideur × 2,2 ; ressort lent (90 / 15) après un saut ou pendant un pont ;
// - cascade : 50 ms de décalage par ligne visible, divisé par 1,05 à chaque ligne sous la ligne active ;
// - lignes inactives : échelle 97 % (ressort masse 2 / amortissement 25 / raideur 100), flou (1 + distance) × 0,8,
//   texte à 20 % ; ligne active : mots chantés à 100 %, à venir à 40 %, dégradé de 0,5 × la hauteur de ligne ;
// - chaque mot monte de 0,05 em pendant qu'il est chanté (au moins 1 s), les mots longs (≥ 1 s, 2 à 7 lettres)
//   grossissent et brillent («强调 » d'AMLL).

// MARK: Ressort (solveur exact d'AMLL, utils/spring.ts)

struct AMLLSpringParams: Equatable {
    var mass: Double = 1
    var damping: Double = 10
    var stiffness: Double = 100
}

final class AMLLSpring {
    private(set) var position: Double
    private var target: Double
    private var time: Double = 0
    private var params: AMLLSpringParams
    private var solver: (Double) -> Double
    private var queued: (pos: Double, wait: Double)?

    init(_ value: Double, _ params: AMLLSpringParams) {
        position = value; target = value; self.params = params
        solver = { _ in value }
    }

    private func velocity(_ t: Double) -> Double {
        let h = 0.001
        return (solver(t + h) - solver(t - h)) / (2 * h)
    }

    func snap(_ v: Double) {
        position = v; target = v; queued = nil; time = 0
        solver = { _ in v }
    }

    func setParams(_ p: AMLLSpringParams) {
        guard p != params else { return }
        params = p
        reset()
    }

    func setTarget(_ v: Double, delay: Double = 0) {
        if delay > 0 {
            queued = (v, delay)
            return
        }
        queued = nil
        guard abs(v - target) > 0.001 else { return }
        target = v
        reset()
    }

    private func reset() {
        let v0 = velocity(time)
        time = 0
        solver = Self.solve(from: position, velocity: v0, to: target, params)
    }

    func update(_ dt: Double) {
        time += dt
        position = solver(time)
        if let q = queued {
            let w = q.wait - dt
            if w <= 0 { queued = nil; setTarget(q.pos) } else { queued = (q.pos, w) }
        }
        if queued == nil, abs(target - position) < 0.01, abs(velocity(time)) < 0.01 { snap(target) }
    }

    var arrived: Bool { queued == nil && abs(target - position) < 0.01 }

    static func solve(from: Double, velocity: Double, to: Double, _ p: AMLLSpringParams) -> (Double) -> Double {
        let delta = to - from
        if 1.0 <= p.damping / (2 * (p.stiffness * p.mass).squareRoot()) {
            let w = -(p.stiffness / p.mass).squareRoot()
            let left = -w * delta - velocity
            return { t in to - (delta + t * left) * exp(t * w) }
        }
        let df = (4 * p.mass * p.stiffness - p.damping * p.damping).squareRoot()
        let left = (p.damping * delta - 2 * p.mass * velocity) / df
        let dfm = 0.5 * df / p.mass
        let dm = -0.5 * p.damping / p.mass
        return { t in to - (cos(t * dfm) * delta + sin(t * dfm) * left) * exp(t * dm) }
    }

    /// Politique de défilement d'AMLL (lyric-player/base/spring.ts).
    static func posYPolicy(seeking: Bool, interval: Double?) -> AMLLSpringParams {
        if seeking || interval == nil { return AMLLSpringParams(mass: 0.9, damping: 15, stiffness: 90) }
        let ms = min(max(interval! * 1000, 100), 800)
        let ratio = pow(1 - (ms - 100) / 700, 0.2)
        let k = 170 + ratio * 50
        return AMLLSpringParams(mass: 0.9, damping: k.squareRoot() * 2.2, stiffness: k)
    }
}

/// Courbe de Bézier cubique (comme CSS cubic-bezier).
struct AMLLBezier {
    let x1, y1, x2, y2: Double
    func callAsFunction(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            if bx(t) < x { lo = t } else { hi = t }
        }
        return by(t)
    }
    static let easeOut = AMLLBezier(x1: 0, y1: 0, x2: 0.58, y2: 1)
    static let empIn = AMLLBezier(x1: 0.2, y1: 0.4, x2: 0.58, y2: 1)
    static let empOut = AMLLBezier(x1: 0.3, y1: 0, x2: 0.58, y2: 1)
    /// La courbe « aller-retour » des mots mis en valeur.
    static func emphasize(_ x: Double) -> Double {
        x < 0.5 ? empIn(min(1, max(0, x / 0.5))) : 1 - empOut(min(1, max(0, (x - 0.5) / 0.5)))
    }
}

// MARK: Moteur de mise en page (lyric-player/base/index.ts → calcLayout)

final class AMLLLyricEngine {
    struct Frame {
        var y: [Double] = []
        var scale: [Double] = []
        var blur: [Double] = []
        var fade: [Double] = []
    }

    private var ys: [AMLLSpring] = []
    private var scales: [AMLLSpring] = []
    private var blur: [Double] = []
    private var fade: [Double] = []
    var heights: [Int: CGFloat] = [:]
    private var lastFocus = -10
    private var lastSig = 0
    private var lastBrowse: CGFloat = 0
    private var lastDate: Date?
    private var lastPlaying = true
    private var lineCount = -1

    func step(date: Date, lines: [LyricLine], focus: Int, latest: Int, highlighted: Set<Int>, playing: Bool,
              anchor: CGFloat, gap: CGFloat, browse: CGFloat?, viewport: CGFloat) -> Frame {
        let n = lines.count
        if n != lineCount {
            lineCount = n
            ys = (0..<n).map { _ in AMLLSpring(Double(viewport) + 200, AMLLSpringParams(mass: 0.9, damping: 15, stiffness: 90)) }
            scales = (0..<n).map { _ in AMLLSpring(100, AMLLSpringParams(mass: 2, damping: 25, stiffness: 100)) }
            blur = Array(repeating: 0, count: n)
            fade = Array(repeating: 0, count: n)
            lastFocus = -10
        }
        let dt = min(0.1, max(0, lastDate.map { date.timeIntervalSince($0) } ?? 0))
        lastDate = date

        // Hauteurs cumulées.
        var tops = [CGFloat](repeating: 0, count: n + 1)
        var sig = n
        for i in 0..<n {
            let h = heights[i] ?? (lines[i].isInterlude ? 0 : 44)
            tops[i + 1] = tops[i] + h + (h > 0.5 ? gap : 0)
            sig = sig &* 31 &+ Int(h.rounded())
        }
        let f = max(0, min(focus, n - 1))
        let base = anchor - tops[f]
        let browsing = browse != nil

        let focusChanged = f != lastFocus
        let layoutChanged = sig != lastSig || playing != lastPlaying
        let browseChanged = browsing && browse != lastBrowse
        if focusChanged || layoutChanged || browseChanged || (!browsing && lastBrowse != 0) {
            let seeking = focusChanged && (f < lastFocus || f > lastFocus + 1) && lastFocus >= 0
            let interval: Double? = f > 0 ? lines[f].time - lines[f - 1].time : nil
            let params = AMLLSpring.posYPolicy(seeking: seeking || lastFocus < 0, interval: interval)
            let stagger = focusChanged && !seeking && !browsing && lastFocus >= 0
            var delay = 0.0
            var baseDelay = stagger ? 0.05 : 0
            for i in 0..<n {
                let target = Double(base + tops[i] + (browse ?? 0))
                ys[i].setParams(params)
                if browseChanged { ys[i].snap(target) } else { ys[i].setTarget(target, delay: delay) }
                let active = highlighted.contains(i) || i == f
                scales[i].setTarget(active || !playing ? 100 : 97, delay: delay)
                let h = Double(heights[i] ?? 44)
                if ys[i].position + h >= 0 {
                    delay += baseDelay
                    if i >= f { baseDelay /= 1.05 }
                }
            }
            lastFocus = f
            lastSig = sig
            lastPlaying = playing
        }
        lastBrowse = browse ?? 0

        var out = Frame()
        out.y.reserveCapacity(n); out.scale.reserveCapacity(n); out.blur.reserveCapacity(n); out.fade.reserveCapacity(n)
        // Transitions CSS d'AMLL : flou et opacité en 0,4 s, fondu de la ligne active en 0,45 s.
        let kBlur = 1 - exp(-dt / 0.13)
        let kFade = 1 - exp(-dt / 0.15)
        for i in 0..<n {
            ys[i].update(dt)
            scales[i].update(dt)
            let active = highlighted.contains(i) || (highlighted.isEmpty && i == f)
            var level = 0.0
            if !active && !browsing {
                let d = i < f ? Double(f - i + 1) : Double(abs(i - latest))
                level = min(5, (1 + d) * 0.8)
            }
            blur[i] += (level - blur[i]) * kBlur
            fade[i] += ((active ? 1 : 0) - fade[i]) * kFade
            out.y.append(ys[i].position)
            out.scale.append(scales[i].position / 100)
            out.blur.append(blur[i])
            out.fade.append(fade[i])
        }
        return out
    }
}

// MARK: Vue

struct AMLLLyricsView: View {
    let lines: [LyricLine]
    @Environment(Player.self) private var player
    @State private var engine = AMLLLyricEngine()
    @State private var drag: CGFloat = 0
    @State private var manual: CGFloat = 0
    @State private var browsing = false
    @State private var resume: Task<Void, Never>?

    static let fontSize: CGFloat = 34
    private let gap: CGFloat = 24
    private let side: CGFloat = 32
    private let anchor: CGFloat = 60.5

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation) { ctx in
                let _ = player.currentTime
                let now = player.liveTime
                let state = timing(now)
                let frame = engine.step(date: ctx.date, lines: lines, focus: state.focus, latest: state.latest,
                                        highlighted: state.highlighted, playing: player.isPlaying,
                                        anchor: anchor, gap: gap, browse: browsing ? manual + drag : nil, viewport: g.size.height)
                ZStack(alignment: .topLeading) {
                    ForEach(lines.indices, id: \.self) { i in
                        let y = frame.y[i]
                        if y > -260, y < Double(g.size.height) + 40 {
                            AMLLLine(line: lines[i], next: i + 1 < lines.count ? lines[i + 1].time : nil,
                                     time: now, fade: frame.fade[i], width: g.size.width - side * 2)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { engine.heights[i] = $0 }
                                .scaleEffect(frame.scale[i], anchor: lines[i].duet ? .trailing : .leading)
                                .blur(radius: frame.blur[i])
                                .offset(x: side, y: y)
                                .contentShape(Rectangle())
                                .onTapGesture { player.seek(to: lines[i].time); stopBrowsing() }
                        }
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                         .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        if !browsing { browsing = true; manual = 0 }
                        resume?.cancel()
                        drag = v.translation.height
                    }
                    .onEnded { v in
                        manual += drag + (v.predictedEndTranslation.height - v.translation.height) * 0.4
                        drag = 0
                        resume = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(3))
                            if !Task.isCancelled { stopBrowsing() }
                        }
                    }
            )
        }
    }

    private func stopBrowsing() { browsing = false; manual = 0; drag = 0 }

    /// Ligne de défilement (la dernière commencée), dernière ligne allumée, et lignes en cours (plusieurs en cas de chevauchement).
    private func timing(_ now: Double) -> (focus: Int, latest: Int, highlighted: Set<Int>) {
        let t = now + 0.1
        let focus = lines.lastIndex { $0.time <= t } ?? 0
        var hi = Set<Int>()
        let lo = max(0, focus - 4)
        if focus >= 0, !lines.isEmpty {
            for i in lo...min(lines.count - 1, focus) {
                let end = lines[i].end ?? (i + 1 < lines.count ? lines[i + 1].time : lines[i].time + 6)
                let next = i + 1 < lines.count ? lines[i + 1].time : .infinity
                if lines[i].time <= t, t < max(end, i == focus ? next : end) { hi.insert(i) }
            }
        }
        if hi.isEmpty, lines.indices.contains(focus), lines[focus].time <= t { hi.insert(focus) }
        return (focus, hi.max() ?? focus, hi)
    }
}

/// Une ligne : les mots qui s'allument un par un, ou les points d'attente pendant un pont.
struct AMLLLine: View {
    let line: LyricLine
    let next: Double?
    let time: Double
    let fade: Double
    let width: CGFloat

    private var fs: CGFloat { AMLLLyricsView.fontSize }

    var body: some View {
        Group {
            if line.isInterlude {
                AMLLDots(start: line.time, end: next ?? line.time + 5, time: time, active: fade > 0.02)
                    .frame(width: width, alignment: .leading)
            } else {
                VStack(alignment: line.duet ? .trailing : .leading, spacing: 4) {
                    AMLLFlow(spacing: 2, trailing: line.duet) {
                        ForEach(Array(tokens.enumerated()), id: \.offset) { k, w in
                            AMLLWord(word: w, timed: !line.words.isEmpty, last: k == tokens.count - 1,
                                     lineStart: line.time, time: time, fade: fade, size: fs)
                        }
                    }
                    if !line.background.isEmpty, fade > 0.01 {
                        AMLLFlow(spacing: 1, trailing: line.duet) {
                            ForEach(Array(line.background.enumerated()), id: \.offset) { k, w in
                                AMLLWord(word: w, timed: true, last: k == line.background.count - 1,
                                         lineStart: line.time, time: time, fade: fade, size: fs * 0.7, background: true)
                            }
                        }
                        .opacity(fade)
                    }
                }
                .frame(width: width, alignment: line.duet ? .trailing : .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }

    /// Mots synchronisés, ou la ligne découpée en mots (qui s'allument tous ensemble, comme Apple Music).
    private var tokens: [LyricWord] {
        if !line.words.isEmpty { return line.words }
        var out: [LyricWord] = []
        var cur = ""
        for ch in line.text {
            cur.append(ch)
            if ch == " " { out.append(LyricWord(text: cur, start: line.time, end: line.time)); cur = "" }
        }
        if !cur.isEmpty { out.append(LyricWord(text: cur, start: line.time, end: line.time)) }
        return out
    }
}

struct AMLLWord: View {
    let word: LyricWord
    let timed: Bool
    let last: Bool
    let lineStart: Double
    let time: Double
    let fade: Double
    let size: CGFloat
    var background = false

    var body: some View {
        let dur = word.end - word.start
        let progress = timed ? min(1, max(0, (time - word.start) / max(0.001, dur))) : (time >= word.start ? 1 : 0)
        // Montée de 0,05 em pendant au moins 1 s, en douceur (float/index.ts).
        let up: Double = background ? 0.1 : 0.05
        let emph = emphasis(dur)
        let rise = emph.lift > 0 ? 0 : AMLLBezier.easeOut(min(1, max(0, (time - word.start) / max(1, dur)))) * up * fade
        Text(word.text)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Color.white.opacity((background ? 0.4 : 1) * (0.2 + 0.2 * fade)))
            .overlay(alignment: .leading) {
                if fade > 0.005 {
                    Text(word.text)
                        .font(.system(size: size, weight: .bold))
                        .foregroundStyle(Color.white.opacity(background ? 0.6 : 1))
                        .mask { AMLLSweep(progress: progress, feather: size * 1.2 * 0.5) }
                        .opacity(fade)
                        .shadow(color: .white.opacity(emph.glow * fade), radius: size * min(0.3, emph.blur * 0.3))
                }
            }
            .fixedSize()
            .scaleEffect(1 + emph.scale, anchor: .bottom)
            .offset(y: -(rise + emph.lift) * size)
    }

    /// Mise en valeur des mots tenus (≥ 1 s, 2 à 7 lettres) : grossit, monte et brille (emphasize/index.ts).
    private func emphasis(_ dur: Double) -> (scale: Double, lift: Double, glow: Double, blur: Double) {
        let trimmed = word.text.trimmingCharacters(in: .whitespaces)
        guard timed, !background, fade > 0.01, dur >= 1, trimmed.count > 1, trimmed.count <= 7 else { return (0, 0, 0, 0) }
        var du = max(1, dur)
        var amount = du / 2; amount = amount > 1 ? amount.squareRoot() : pow(amount, 3)
        var blur = du / 3; blur = blur > 1 ? blur.squareRoot() : pow(blur, 3)
        amount *= 0.6; blur *= 0.5
        if last { amount *= 1.6; blur *= 1.5; du *= 1.2 }
        amount = min(1.2, amount); blur = min(0.8, blur)
        let x = min(1, max(0, (time - word.start) / du))
        let e = AMLLBezier.emphasize(x)
        let xf = min(1, max(0, (time - word.start) / (du * 1.4)))
        // Remplace la montée normale : arc sin(x·π) × 0,05 em + 0,05 em, plus 0,025 em × intensité au sommet.
        let lift = (sin(xf * .pi) * 0.05 + xf * 0.05 + 0.025 * amount * e) * fade
        return (e * 0.1 * amount * fade, lift, e * blur, blur)
    }
}

/// Le dégradé qui balaie le mot : chanté à 100 %, à venir transparent (le calque du dessous reste à 40 %).
struct AMLLSweep: View {
    let progress: Double
    let feather: CGFloat

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let edge = CGFloat(progress) * (w + feather) - feather
            let a = edge / w, b = (edge + feather) / w
            if a >= 1 {
                Color.black
            } else if b <= 0 {
                Color.clear
            } else {
                LinearGradient(stops: stops(a: a, b: b), startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    private func stops(a: CGFloat, b: CGFloat) -> [Gradient.Stop] {
        func alpha(_ x: CGFloat) -> Double { Double(min(1, max(0, (b - x) / max(0.0001, b - a)))) }
        var s: [Gradient.Stop] = [.init(color: .black.opacity(alpha(0)), location: 0)]
        if a > 0 { s.append(.init(color: .black, location: a)) }
        if b < 1 { s.append(.init(color: .clear, location: b)) }
        s.append(.init(color: .black.opacity(alpha(1)), location: 1))
        return s
    }
}

/// Les trois points d'attente pendant un pont : ils s'allument l'un après l'autre en respirant.
struct AMLLDots: View {
    let start: Double
    let end: Double
    let time: Double
    let active: Bool

    var body: some View {
        if active {
            let dur = max(0.5, end - start)
            let p = min(1, max(0, (time - start) / dur))
            let breathe = 1 + 0.08 * sin((time - start) * 2 * .pi / 1.6)
            let out = min(1, max(0, (end - time) / 0.35))
            HStack(spacing: 9) {
                ForEach(0..<3, id: \.self) { k in
                    let lit = min(1, max(0, p * 3 - Double(k)))
                    Circle()
                        .fill(Color.white.opacity(0.25 + 0.75 * lit))
                        .frame(width: 11, height: 11)
                }
            }
            .scaleEffect(breathe * (0.3 + 0.7 * out), anchor: .leading)
            .opacity(out)
            .frame(height: 34, alignment: .leading)
            .padding(.leading, 2)
        } else {
            Color.clear.frame(height: 0)
        }
    }
}

/// Mise en page des mots, ligne après ligne (comme un paragraphe).
struct AMLLFlow: Layout {
    var spacing: CGFloat
    var trailing = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let h = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        let w = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews)
        var y = bounds.minY
        for r in rows {
            var x = trailing ? bounds.maxX - r.width : bounds.minX
            for i in r.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + r.height - s.height), anchor: .topLeading, proposal: .unspecified)
                x += s.width
            }
            y += r.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + s.width > width + 0.5, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += s.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, s.height)
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

// MARK: Paroles mot par mot depuis AMLL TTML DB (indexée par identifiant Apple Music)

enum AMLLTTMLService {
    private struct Search: Decodable {
        struct Item: Decodable {
            let trackId: Int?
            let trackName: String?
            let artistName: String?
            let trackTimeMillis: Double?
        }
        let results: [Item]
    }

    private static let triedKey = "amllTTMLTried"

    static func alreadyTried(_ id: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: triedKey) ?? []).contains(id.uuidString)
    }

    static func markTried(_ id: UUID) {
        var a = UserDefaults.standard.stringArray(forKey: triedKey) ?? []
        a.append(id.uuidString)
        UserDefaults.standard.set(Array(a.suffix(3000)), forKey: triedKey)
    }

    /// Cherche le morceau sur Apple Music (recherche iTunes publique), puis ses paroles mot par mot dans AMLL TTML DB.
    static func find(title: String, artist: String, duration: Double) async -> String? {
        let term = "\(artist) \(title)"
        for country in ["fr", "us"] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: "song"),
                            .init(name: "limit", value: "15"), .init(name: "country", value: country)]
            guard let url = c.url,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let s = try? JSONDecoder().decode(Search.self, from: data) else { continue }
            let nt = norm(title), na = norm(artist)
            let good = s.results.filter { r in
                let t = norm(r.trackName ?? ""), a = norm(r.artistName ?? "")
                let titleOK = t == nt || t.hasPrefix(nt) || nt.hasPrefix(t)
                let artistOK = na.isEmpty || a.contains(na) || na.contains(a)
                let durOK = duration <= 0 || abs((r.trackTimeMillis ?? 0) / 1000 - duration) < 4
                return titleOK && artistOK && durOK
            }
            for r in good.prefix(4) {
                guard let id = r.trackId,
                      let u = URL(string: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/am-lyrics/\(id).ttml"),
                      let (d, resp) = try? await URLSession.shared.data(from: u),
                      (resp as? HTTPURLResponse)?.statusCode == 200,
                      let text = String(data: d, encoding: .utf8), TTMLParser.looksLikeTTML(text),
                      (TTMLParser.parse(text)?.count ?? 0) > 2 else { continue }
                return text
            }
        }
        return nil
    }

    private static func norm(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        for sep in [" (", " [", " - ", " feat"] { if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) } }
        return t.filter { $0.isLetter || $0.isNumber }
    }
}
