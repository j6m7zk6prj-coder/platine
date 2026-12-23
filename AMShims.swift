import SwiftUI
import AVFoundation

// Petites pièces de Platine 17 dont ont besoin le lecteur, les paroles, la Bibliothèque et la Recherche
// façon Apple Music, adaptées à la base 13.2.

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    func mix(_ other: Color, _ t: Double) -> Color {
        let a = UIColor(self), b = UIColor(other)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(t)
        return Color(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, opacity: a1 + (a2 - a1) * k)
    }
}

enum SimpleSource {
    static let key = "amSource"
    static func set(_ s: String) { UserDefaults.standard.set(s, forKey: key) }
}

@MainActor
final class SimpleFeedback {
    static let shared = SimpleFeedback()
    weak var library: Library?
    func show(_ text: String, icon: String = "checkmark.circle.fill") { library?.message = text }
    func remove(_ ids: [UUID], label: String, library: Library) {
        library.remove(Set(ids))
        library.message = "« \(label) » supprimé"
    }
}

struct SimpleEmpty: View {
    let icon: String
    let title: String
    let text: String
    var body: some View {
        ContentUnavailableView(title, systemImage: icon, description: text.isEmpty ? nil : Text(text))
    }
}

enum SimpleImportMode { case album, loose }

/// Import direct (la base 13.2 trouve album, pochette et paroles toute seule).
struct SimpleImportReview: View {
    let urls: [URL]
    let mode: SimpleImportMode
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ProgressView("Import…")
            .task {
                await library.importFiles(urls)
                dismiss()
            }
    }
}

struct SimpleEditSheet: View {
    enum Target { case track(UUID), album(String) }
    let target: Target
    var onAlbumRenamed: (String) -> Void = { _ in }
    @Environment(Library.self) private var library
    var body: some View {
        switch target {
        case .track(let id): TrackInfoEditor(trackID: id)
        case .album(let a):
            if let first = library.album(a)?.tracks.first { TrackInfoEditor(trackID: first.id) }
        }
    }
}

extension View {
    /// Verre Liquid Glass sur iOS 26, matière floue avant.
    @ViewBuilder func platineGlass<S: Shape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }
}

/// La Bibliothèque façon Apple Music, dans sa pile de navigation.
struct AMLibraryStack: View {
    @State private var router = AMRouter.shared
    @State private var showSettings = false
    var body: some View {
        NavigationStack(path: $router.paths[1]) {
            AMLibrary(showSettings: $showSettings)
                .navigationDestination(for: AMRoute.self) { AMDestination(route: $0) }
        }
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
    }
}

/// La Recherche façon Apple Music.
struct AMSearchStack: View {
    @State private var router = AMRouter.shared
    var body: some View {
        NavigationStack(path: $router.paths[2]) {
            AMSearch()
                .navigationDestination(for: AMRoute.self) { AMDestination(route: $0) }
        }
    }
}

// MARK: Paroles (valeurs mesurées sur Apple Music)

struct SimpleLyrics: View {
    let track: Track
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var lines: [LyricLine]?
    @State private var searching = false
    @State private var notFound = false

    var body: some View {
        Group {
            if let lines, !lines.isEmpty {
                synced(lines)
            } else if let l = track.lyrics, !l.isEmpty {
                ScrollView {
                    Text(LyricsParser.plainText(l))
                        .font(.system(size: 20, weight: .semibold))
                        .lineSpacing(10)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .padding(.horizontal, 28)
                }
                .scrollIndicators(.hidden)
                .mask(fade)
            } else if searching {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Text("Pas de paroles").font(.system(size: 20, weight: .semibold))
                    Text(notFound ? "Aucune parole trouvée pour ce morceau." : "Ce morceau n’a pas encore de paroles.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(notFound ? "Réessayer" : "Chercher les paroles") { Task { await search() } }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .padding(.top, 4)
                    // Si rien n'est trouvé : coller des paroles copiées ailleurs (Genius, Notes…).
                    Button("Coller depuis le presse-papiers", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            library.setLyrics(track.id, text)
                            SimpleFeedback.shared.show("Paroles ajoutées")
                        } else {
                            SimpleFeedback.shared.show("Le presse-papiers est vide", icon: "exclamationmark.circle.fill")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
        .task(id: track.id.uuidString + (track.lyrics ?? "")) {
            lines = track.lyrics.flatMap { LyricsParser.isSynced($0) ? LyricsParser.parse($0) : nil }
            if track.lyrics == nil && !notFound { await search() }
            // Paroles ligne par ligne déjà là : on cherche une fois la version mot par mot (AMLL TTML DB).
            else if let l = lines, !l.contains(where: { !$0.words.isEmpty }), !AMLLTTMLService.alreadyTried(track.id) {
                let id = track.id
                AMLLTTMLService.markTried(id)
                if let ttml = await AMLLTTMLService.find(title: track.title, artist: track.artist, duration: track.duration) {
                    library.setLyrics(id, ttml)
                }
            }
        }
        .onChange(of: track.id) { _, _ in notFound = false }
    }

    private func synced(_ lines: [LyricLine]) -> some View {
        AMLLLyricsView(lines: lines)
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                               .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func search() async {
        guard !searching else { return }
        let id = track.id
        searching = true
        AMLLTTMLService.markTried(id)
        var found = await AMLLTTMLService.find(title: track.title, artist: track.artist, duration: track.duration)
        if found == nil { found = await LyricsService.search(title: track.title, artist: track.artist, duration: track.duration) }
        searching = false
        if let found { library.setLyrics(id, found) } else { notFound = true }
    }
}

struct SimpleGlowLine: View {
    let text: String
    let start: Double
    let end: Double
    let active: Bool
    let past: Bool
    @Environment(Player.self) private var player
    @State private var height: CGFloat = 0

    private let size: CGFloat = 34

    var body: some View {
        label
            .foregroundStyle(Color.white.opacity(active ? 0.55 : 0.22))
            .overlay(alignment: .topLeading) {
                if active {
                    TimelineView(.animation(paused: !player.isPlaying)) { _ in
                        let _ = player.currentTime
                        label
                            .foregroundStyle(Color.white)
                            .mask(alignment: .topLeading) { SweepMask(progress: progress(player.liveTime), rows: rows) }
                    }
                    // La lueur : deux halos, un serré et un large.
                    .shadow(color: Color.white.opacity(0.18), radius: 4)
                    .transition(.opacity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .scaleEffect(1, anchor: .leading)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: active)
            .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text).font(.system(size: size, weight: .bold)).lineSpacing(2)
    }

    private var rows: Int {
        max(1, Int(((height + 2) / (size * 1.193 + 2)).rounded()))
    }

    /// Avance lettre par lettre : la progression saute d'une lettre à la suivante, avec un petit fondu.
    private func progress(_ time: Double) -> Double {
        let length = max(0.6, min(end - start, 8) * 0.9)
        let p = min(1, max(0, (time + 0.2 - start) / length))
        let n = Double(max(1, text.count))
        let step = (p * n).rounded(.down)
        let frac = min(1, (p * n - step) * 3)
        return min(1, (step + frac) / n)
    }
}

struct AppleLyricsStack: View {
    let lines: [LyricLine]
    let active: Int
    @Environment(Player.self) private var player
    @State private var heights: [Int: CGFloat] = [:]
    @State private var drag: CGFloat = 0
    @State private var manual: CGFloat = 0
    @State private var browsing = false
    @State private var resume: Task<Void, Never>?

    // Valeurs d'Apple Music sur iPhone : 34 pt gras, 2 pt d'interligne, ~30 pt entre deux lignes.
    private let gap: CGFloat = 24
    private let side: CGFloat = 32

    var body: some View {
        GeometryReader { g in
            let anchor: CGFloat = 60.5
            let focus = max(active, 0)
            let base = anchor - top(of: focus) + (browsing ? manual + drag : 0)
            ZStack(alignment: .topLeading) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { i, l in
                    let end = i + 1 < lines.count ? lines[i + 1].time : l.time + 5
                    let d = i - focus
                    SimpleGlowLine(text: l.isInterlude ? "• • •" : l.text, start: l.time, end: end,
                                   active: i == active, past: i < active)
                        .frame(width: g.size.width - side * 2, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[i] = $0 }
                        .blur(radius: browsing || i == active ? 0 : min(5, 3.5 + CGFloat(abs(d) - 1) * 0.4))
                        .offset(x: side, y: base + top(of: i))
                        // La cascade : les lignes du dessous partent chacune un peu plus tard.
                        .animation(browsing ? nil : .spring(response: 0.55, dampingFraction: 0.8)
                                    .delay(d > 0 ? min(Double(d), 8) * 0.06 : 0), value: active)
                        .contentShape(Rectangle())
                        .onTapGesture { player.seek(to: l.time); stopBrowsing() }
                        .opacity(abs(d) > 14 ? 0 : 1)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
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

    private func stopBrowsing() {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) { browsing = false; manual = 0; drag = 0 }
    }

    /// Position du haut de la ligne i dans la pile.
    private func top(of i: Int) -> CGFloat {
        guard i > 0 else { return 0 }
        var y: CGFloat = 0
        for k in 0..<min(i, lines.count) { y += (heights[k] ?? 44) + gap }
        return y
    }
}
