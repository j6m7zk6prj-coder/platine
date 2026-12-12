import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Platine simple : fond noir, accent bleu, sans Liquid Glass.
//
// Deux onglets (Bibliothèque, Playlists), un mini-lecteur classique posé sur la barre d'onglets
// et un lecteur plein écran en feuille. Le reste de l'app reviendra fonctionnalité par fonctionnalité.

enum SimpleStyle {
    /// Une couleur pour le mode sombre et une pour le mode clair.
    static func dyn(_ dark: Double, _ light: Double, alpha: Double = 1) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light
            ? UIColor(white: light, alpha: alpha) : UIColor(white: dark, alpha: alpha) })
    }
    static func dynRGB(_ d: (Double, Double, Double), _ l: (Double, Double, Double)) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light
            ? UIColor(red: l.0 / 255, green: l.1 / 255, blue: l.2 / 255, alpha: 1)
            : UIColor(red: d.0 / 255, green: d.1 / 255, blue: d.2 / 255, alpha: 1) })
    }
    static let bg = dyn(0, 1)
    static let bar = dyn(0.114, 0.97)
    static let card = dyn(0.17, 0.93)
    static let sheet = dyn(0.145, 0.97)
    static let sheetLow = dyn(0.175, 0.93)
    static let button = dyn(0.13, 0.94)
    static let separator = dyn(0.34, 0.8)
    static let grabber = dyn(0.52, 0.78)
    static let line = Color(UIColor { $0.userInterfaceStyle == .light
        ? UIColor(white: 0, alpha: 0.12) : UIColor(white: 1, alpha: 0.12) })
    static let secondary = Color(UIColor { $0.userInterfaceStyle == .light
        ? UIColor(white: 0, alpha: 0.5) : UIColor(white: 1, alpha: 0.55) })
    /// Le halo : une lueur claire en mode sombre, une ombre douce en mode clair.
    static func halo(_ strength: Double) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light
            ? UIColor(white: 0, alpha: strength * 0.9) : UIColor(white: 1, alpha: strength) })
    }
}

/// La pochette avec son halo lumineux : une copie floue derrière elle, de ses propres couleurs.
struct GlowArtwork: View {
    let track: Track?
    var animated = false
    var radius: CGFloat = 0
    var glow: CGFloat = 8
    var strength: Double = 0.25

    var body: some View {
        ArtworkView(track: track, animated: animated, cornerRadius: radius, bordered: false)
            .background {
                // Le halo de Sonora : une lueur grise douce et uniforme tout autour de la pochette.
                Rectangle()
                    .fill(SimpleStyle.halo(strength))
                    .blur(radius: glow)
            }
    }
}

struct SimpleRoot: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var tab = 0
    @State private var showPlayer = false
    @AppStorage("simpleLightMode") private var lightMode = false
    @Namespace private var zoom

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                NavigationStack { SimpleLibraryView() }
                    .opacity(tab == 0 ? 1 : 0)
                    .allowsHitTesting(tab == 0)
                NavigationStack { SimplePlaylistsView() }
                    .opacity(tab == 1 ? 1 : 0)
                    .allowsHitTesting(tab == 1)
            }
            .overlay(alignment: .bottom) { SimpleToastBar().padding(.bottom, 10) }
            if player.currentID != nil {
                SimpleMiniPlayer(zoom: zoom) { showPlayer = true }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            SimpleTabBar(tab: $tab)
        }
        .background(SimpleStyle.bg.ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .animation(.easeOut(duration: 0.25), value: player.currentID == nil)
        .sheet(isPresented: $showPlayer) {
            SimplePlayerSheet()
                // La pochette du mini lecteur s'agrandit jusqu'au lecteur (transition officielle d'iOS).
                .zoomTransition("nowPlayingArt", in: zoom)
                .scrollIndicators(.hidden)
                .presentationDragIndicator(.hidden)
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(12)
        }
        .background { SimpleChorusHaptics() }
        .sensoryFeedback(.success, trigger: SimpleFeedback.shared.success)
        .tint(.blue)
        // Pas de barre de défilement nulle part, comme Sonora.
        .scrollIndicators(.hidden)
        .preferredColorScheme(lightMode ? .light : .dark)
    }
}

// MARK: Barre d'onglets et mini-lecteur

struct SimpleTabBar: View {
    @Binding var tab: Int

    var body: some View {
        HStack {
            item(0, "Bibliothèque", "folder")
            item(1, "Playlists", "music.note.list")
        }
        .padding(.top, 5)
        .frame(height: 49, alignment: .top)
        .sensoryFeedback(.selection, trigger: tab)
        .background(SimpleStyle.bar.ignoresSafeArea(edges: .bottom))
    }

    private func item(_ i: Int, _ title: String, _ icon: String) -> some View {
        Button { if tab != i { tab = i } } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .symbolVariant(tab == i ? .fill : .none)
                    .font(.system(size: 21))
                    .frame(height: 26)
                    .symbolEffect(.bounce, value: i == 1 ? SimpleFeedback.shared.playlistBump : 0)
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(tab == i ? Color.blue : Color(white: 0.56))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == i ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

struct SimpleMiniPlayer: View {
    var zoom: Namespace.ID
    var open: () -> Void
    @State private var tapped = 0
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        HStack(spacing: 19) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: 0, bordered: false)
                .frame(width: 50, height: 50)
                .zoomSource("nowPlayingArt", in: zoom)
            Text(t?.title ?? "")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { tapped += 1; player.previous() } label: { Image(systemName: "backward.fill") }
                .padding(.trailing, 4)
                .accessibilityLabel("Précédent")
            Button { tapped += 1; player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 14)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.trailing, 4)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            Button { tapped += 1; player.next() } label: { Image(systemName: "forward.fill") }
                .accessibilityLabel("Suivant")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tapped)
        .font(.system(size: 16))
        .foregroundStyle(Color(white: 0.56))
        .buttonStyle(.plain)
        .padding(.trailing, 21)
        .frame(height: 50)
        .background(SimpleStyle.bar)
        .overlay(alignment: .bottom) { SimpleStyle.separator.frame(height: 1 / 3) }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// Petit message en bas (« 1 titre importé »), qui disparaît tout seul.
struct SimpleToast: View {
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if let m = library.message {
                Label(m, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(SimpleStyle.card))
                    .overlay(Capsule().strokeBorder(SimpleStyle.line))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .task(id: m) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { if library.message == m { library.message = nil } }
                    }
            }
        }
        .animation(.easeOut(duration: 0.25), value: library.message)
    }
}

// MARK: Bibliothèque

struct SimpleLibraryView: View {
    @Environment(Library.self) private var library
    @AppStorage("simpleChorusHaptic") private var chorusHaptic = true
    @AppStorage("simpleLightMode") private var lightMode = false
    @Environment(AppSettings.self) private var settings
    @Environment(Player.self) private var player
    @AppStorage("simpleSection") private var section = 0
    @AppStorage("simpleSort") private var sort = 0
    /// Grille « Petite » (3 colonnes) ou « Grande » (2 colonnes), comme Sonora.
    @AppStorage("simpleGridSmall") private var smallGrid = false
    @State private var searching = false
    @State private var query = ""
    @State private var importMode: SimpleImportMode?
    @State private var pickFiles = false
    @State private var picked: [URL] = []
    @State private var showReview = false
    @State private var showWifi = false

    private var albums: [AlbumInfo] {
        var a = library.albums.filter { !$0.tracks[0].album.isEmpty }
        func played(_ x: AlbumInfo) -> Date { x.tracks.compactMap(\.lastPlayed).max() ?? .distantPast }
        func firstAdd(_ x: AlbumInfo) -> Date { x.tracks.map(\.addedAt).min() ?? .distantPast }
        func name(_ x: String, _ y: String) -> Bool { x.localizedStandardCompare(y) == .orderedAscending }
        switch SimpleSort(rawValue: sort) ?? .recentlyAdded {
        case .recentlyAdded: a.sort { $0.latestAdd > $1.latestAdd }
        case .firstAdded: a.sort { firstAdd($0) < firstAdd($1) }
        case .recentlyPlayed: a.sort { played($0) > played($1) }
        case .nameAZ: a.sort { name($0.title, $1.title) }
        case .nameZA: a.sort { name($1.title, $0.title) }
        case .artistAZ: a.sort { $0.artist == $1.artist ? name($0.title, $1.title) : name($0.artist, $1.artist) }
        case .artistZA: a.sort { $0.artist == $1.artist ? name($0.title, $1.title) : name($1.artist, $0.artist) }
        }
        guard !query.isEmpty else { return a }
        return a.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
    }

    private var loose: [Track] {
        var t = library.tracks.filter { $0.album.isEmpty }
        func name(_ x: String, _ y: String) -> Bool { x.localizedStandardCompare(y) == .orderedAscending }
        switch SimpleSort(rawValue: sort) ?? .recentlyAdded {
        case .recentlyAdded: t.sort { $0.addedAt > $1.addedAt }
        case .firstAdded: t.sort { $0.addedAt < $1.addedAt }
        case .recentlyPlayed: t.sort { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        case .nameAZ: t.sort { name($0.title, $1.title) }
        case .nameZA: t.sort { name($1.title, $0.title) }
        case .artistAZ: t.sort { name($0.displayArtist, $1.displayArtist) }
        case .artistZA: t.sort { name($1.displayArtist, $0.displayArtist) }
        }
        guard !query.isEmpty else { return t }
        return t.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.displayArtist.localizedCaseInsensitiveContains(query) }
    }

    private var artists: [ArtistInfo] {
        let zToA = SimpleSort(rawValue: sort) == .nameZA || SimpleSort(rawValue: sort) == .artistZA
        let a = library.artists.sorted { ($0.name.localizedStandardCompare($1.name) == .orderedAscending) != zToA }
        guard !query.isEmpty else { return a }
        return a.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // L'en-tête et le sélecteur restent en place ; les pochettes passent derrière, comme Sonora.
            VStack(alignment: .leading, spacing: 0) {
                header
                if searching {
                    SimpleSearchField(text: $query) {
                        query = ""
                        searching = false
                    }
                    .padding(.top, 6)
                    .transition(.opacity)
                }
                SimpleSegments(titles: ["Albums", "Artistes", "Titres seuls"], selection: $section)
                    .padding(.horizontal, -12)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 12)
            .background(SimpleStyle.bg.ignoresSafeArea(edges: .top))
            .zIndex(1)
            .animation(.easeOut(duration: 0.2), value: searching)
            ScrollView {
                Group {
                    switch section {
                    case 1: artistList
                    case 2: looseList
                    default: albumGrid
                    }
                }
                .transaction { $0.animation = nil }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .scrollClipDisabled()
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
        .background(SimpleStyle.bg)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showWifi) { WifiTransferView() }
        .fileImporter(isPresented: $pickFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                picked = urls
                showReview = true
            }
        }
        .sheet(isPresented: $showReview) {
            SimpleImportReview(urls: picked, mode: importMode ?? .loose)
                .presentationBackground(SimpleStyle.sheet)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 29) {
                Menu {
                    // Comme Sonora : la taille de la grille, puis les tris.
                    Picker("Taille", selection: $smallGrid) {
                        Label("Petite", systemImage: "square.grid.3x3").tag(true)
                        Label("Grande", systemImage: "square.grid.2x2").tag(false)
                    }
                    Picker("Trier", selection: $sort) {
                        ForEach(SimpleSort.allCases) { s in Text(s.label).tag(s.rawValue) }
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .accessibilityLabel("Trier")
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Rechercher")
                Menu {
                    Button("Nouvel album", systemImage: "rectangle.stack.badge.plus") { open(.album) }
                    Button("Importer des titres", systemImage: "music.note") { open(.loose) }
                    Button("Synchroniser les nouveaux imports", systemImage: "square.and.arrow.down") { sync() }
                    Button("Autres méthodes (Wi‑Fi)", systemImage: "info.circle") { showWifi = true }
                    Section {
                        Menu("Réglages", systemImage: "gearshape") {
                            Toggle(isOn: Bindable(settings).animatedArtwork) {
                                Label("Pochettes animées", systemImage: "play.square.stack")
                            }
                            Toggle(isOn: $lightMode) {
                                Label("Mode clair", systemImage: "sun.max")
                            }
                            Toggle(isOn: $chorusHaptic) {
                                Label("Vibrer au refrain", systemImage: "iphone.radiowaves.left.and.right")
                            }
                        }
                    }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Ajouter")
            }
            .font(.system(size: 23, weight: .regular))
            .foregroundStyle(.blue)
            .frame(height: 44)
            .padding(.horizontal, 6)

            HStack(spacing: 17) {
                Text("Bibliothèque").font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                SimplePlayAll(ids: library.tracks.map(\.id))
            }
            .frame(height: 41)
            .padding(.top, 3)
            .padding(.horizontal, 5)
        }
    }

    private func open(_ mode: SimpleImportMode) {
        importMode = mode
        // On attend que le menu soit refermé, sinon iOS n'ouvre pas Fichiers.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            pickFiles = true
        }
    }

    private func sync() {
        Task {
            let found = await library.scanInbox()
            library.message = found.isEmpty ? "Aucun nouveau fichier" : (found.count == 1 ? "1 titre importé" : "\(found.count) titres importés")
        }
    }

    private var albumGrid: some View {
        Group {
            if albums.isEmpty {
                SimpleEmpty(icon: query.isEmpty ? "square.stack" : "magnifyingglass",
                            title: query.isEmpty ? "Aucun album" : "Aucun résultat pour « \(query) »",
                            text: query.isEmpty ? "Ajoute ta musique depuis Fichiers ou en Wi‑Fi depuis ton ordinateur."
                                                : "Vérifie l’orthographe ou essaie avec le nom de l’artiste.",
                            actionTitle: query.isEmpty ? "Importer des titres" : nil,
                            action: query.isEmpty ? { open(.album) } : nil)
            } else {
                let gap: CGFloat = smallGrid ? 12 : 16
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: smallGrid ? 3 : 2),
                          spacing: smallGrid ? 18 : 24) {
                    ForEach(albums) { a in
                        NavigationLink { SimpleAlbumView(albumID: a.id) } label: {
                            VStack(spacing: 2) {
                                GlowArtwork(track: a.cover)
                                    .aspectRatio(1, contentMode: .fit)
                                    .padding(.bottom, 5)
                                Text(a.title).font(.system(size: smallGrid ? 13 : 15, weight: .semibold)).lineLimit(1)
                                Text(a.artist).font(.system(size: smallGrid ? 13 : 15)).foregroundStyle(Color(white: 0.55)).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Lire", systemImage: "play") { SimpleSource.set(a.title); player.play(ids: a.tracks.map(\.id), shuffled: false) }
                            Button("Aléatoire", systemImage: "shuffle") { SimpleSource.set(a.title); player.play(ids: a.tracks.map(\.id), shuffled: true) }
                            Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                player.playNext(a.tracks.map(\.id))
                                SimpleFeedback.shared.show("« \(a.title) » sera lu ensuite", icon: "text.line.first.and.arrowtriangle.forward")
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 19)
            }
        }
    }

    private var artistList: some View {
        LazyVStack(spacing: 0) {
            ForEach(artists) { a in
                NavigationLink { SimpleArtistView(artistID: a.id) } label: {
                    HStack(spacing: 12) {
                        ArtworkView(track: a.albums.first?.cover ?? a.tracks.first, animated: false, small: true,
                                    cornerRadius: 31, bordered: false)
                            .frame(width: 62, height: 62)
                        Text(a.name).font(.title3.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SimpleStyle.secondary)
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { SimpleStyle.line.frame(height: 0.5) }
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
    }

    private var looseList: some View {
        Group {
            if loose.isEmpty {
                SimpleEmpty(icon: "music.note", title: "Aucun titre seul",
                            text: "Ajoute ici les sons qui ne font pas partie d’un album, comme des inédits ou des singles.")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(loose) { t in
                        SimpleTrackRow(track: t, number: nil, queue: loose.map(\.id))
                    }
                }
                .padding(.top, 6)
            }
        }
    }
}

enum SimpleImportMode { case album, loose }

/// Les tris du menu ⇅, dans l'ordre de Sonora.
enum SimpleSort: Int, CaseIterable, Identifiable {
    case recentlyAdded, firstAdded, recentlyPlayed, nameAZ, nameZA, artistAZ, artistZA
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .recentlyAdded: return "Ajouts récents"
        case .firstAdded: return "Premiers ajouts"
        case .recentlyPlayed: return "Écoutés récemment"
        case .nameAZ: return "Nom A-Z"
        case .nameZA: return "Nom Z-A"
        case .artistAZ: return "Artiste A-Z"
        case .artistZA: return "Artiste Z-A"
        }
    }
}

/// D'où vient la lecture (« Bibliothèque », le nom de l'album, de l'artiste ou de la playlist) :
/// Sonora l'affiche en haut du lecteur.
enum SimpleSource {
    static let key = "simpleSource"
    static let library = "Bibliothèque"
    static func set(_ name: String) { UserDefaults.standard.set(name, forKey: key) }
}

/// « Tout lire ⤨ » : touche le texte pour tout lire, le symbole pour l'aléatoire.
struct SimplePlayAll: View {
    let ids: [UUID]
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 10) {
            Button("Tout lire") { SimpleSource.set(SimpleSource.library); player.play(ids: ids, shuffled: false) }
            Button { SimpleSource.set(SimpleSource.library); player.play(ids: ids, shuffled: true) } label: { Image(systemName: "shuffle") }
                .accessibilityLabel("Tout lire en aléatoire")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.blue)
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .frame(height: 34)
        .background(Capsule().fill(SimpleStyle.dyn(0.1, 0.94)))
        .overlay(Capsule().strokeBorder(SimpleStyle.dyn(0.14, 0.86), lineWidth: 1))
        .disabled(ids.isEmpty)
    }
}

struct SimpleSegments: View {
    let titles: [String]
    @Binding var selection: Int
    @State private var leftEdge: CGFloat = 0
    @State private var rightEdge: CGFloat = 1
    @State private var moving = false

    private let back = SimpleStyle.dynRGB((26, 25, 29), (238, 238, 239))
    private let thumb = SimpleStyle.dynRGB((81, 80, 86), (255, 255, 255))
    private let divider = SimpleStyle.dynRGB((53, 52, 56), (200, 200, 204))

    var body: some View {
        GeometryReader { g in
            let w = (g.size.width - 5) / CGFloat(max(titles.count, 1))
            ZStack(alignment: .leading) {
                // Les traits entre les sections, cachés à côté de la sélection.
                ForEach(1..<max(titles.count, 1), id: \.self) { i in
                    divider.frame(width: 1, height: 13)
                        .offset(x: 2.5 + w * CGFloat(i) - 0.5)
                        .opacity(i == selection || i == selection + 1 ? 0 : 1)
                }
                // Une seule pastille qui glisse : rien ne disparaît ni ne clignote.
                RoundedRectangle(cornerRadius: 7)
                    .fill(thumb)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 3)
                    .frame(width: max(w, w * (rightEdge - leftEdge)), height: 27)
                    // Pendant le trajet, la pastille s'étire puis se resserre, comme le sélecteur d'iOS.
                    .scaleEffect(y: moving ? 1.06 : 1)
                    .offset(x: 2.5 + w * leftEdge)
                HStack(spacing: 0) {
                    ForEach(titles.indices, id: \.self) { i in
                        Text(titles[i])
                            .font(.system(size: 13, weight: selection == i ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(width: w, height: 32)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard selection != i else { return }
                                move(to: i)
                            }
                            .accessibilityElement()
                            .accessibilityLabel(titles[i])
                            .accessibilityAddTraits(selection == i ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, 2.5)
            }
            .frame(width: g.size.width, height: 32, alignment: .leading)
        }
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 9).fill(back))
        .onAppear { leftEdge = CGFloat(selection); rightEdge = CGFloat(selection + 1) }
        // La petite vibration au changement de section, comme le sélecteur d'iOS.
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func move(to i: Int) {
        let goingRight = i > selection
        selection = i
        let fast = Animation.spring(response: 0.26, dampingFraction: 0.82)
        let slow = Animation.spring(response: 0.46, dampingFraction: 0.78)
        // Le bord qui part devant file vite, l'autre suit avec du retard : la pastille s'étire.
        withAnimation(goingRight ? fast : slow) { rightEdge = CGFloat(i + 1) }
        withAnimation(goingRight ? slow : fast) { leftEdge = CGFloat(i) }
        withAnimation(.easeOut(duration: 0.15)) { moving = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { moving = false }
        }
    }
}

struct SimpleSearchField: View {
    @Binding var text: String
    var cancel: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            field
            Button("Annuler") {
                focused = false
                cancel()
            }
            .foregroundStyle(.blue)
        }
        .onAppear { focused = true }
        .onDisappear { focused = false }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(SimpleStyle.secondary)
            TextField("Rechercher", text: $text)
                .focused($focused)
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SimpleStyle.secondary) }
                    .accessibilityLabel("Effacer")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10).fill(SimpleStyle.card))
    }
}

struct SimpleEmpty: View {
    let icon: String
    let title: String
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        // L'écran vide officiel d'iOS : un symbole, un titre, une phrase, et quoi faire ensuite.
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            if !text.isEmpty { Text(text) }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

// MARK: Lignes de titres

struct SimpleTrackRow: View {
    let track: Track
    /// Numéro de piste (page album) ; sinon la pochette.
    let number: Int?
    let queue: [UUID]
    var source = SimpleSource.library
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    @State private var editArt = false

    var body: some View {
        let current = player.currentID == track.id
        HStack(spacing: 12) {
            if number == nil {
                ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
                    .frame(width: 46, height: 46)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.body).foregroundStyle(current ? Color.blue : Color.primary).lineLimit(1)
                Text(track.displayArtist).font(.system(size: 15)).foregroundStyle(SimpleStyle.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(formatTime(track.duration)).font(.footnote).foregroundStyle(SimpleStyle.secondary).monospacedDigit()
            Menu {
                Menu("Ajouter à une playlist", systemImage: "plus.square") {
                    Button("Nouvelle playlist", systemImage: "plus") {
                        _ = library.createPlaylist(name: track.title, trackIDs: [track.id])
                        SimpleFeedback.shared.playlistBump += 1
                        SimpleFeedback.shared.success += 1
                        SimpleFeedback.shared.show("Playlist « \(track.title) » créée", icon: "checkmark.circle.fill")
                    }
                    ForEach(library.playlists) { p in
                        Button(p.name) {
                            library.add([track.id], toPlaylist: p.id)
                            SimpleFeedback.shared.playlistBump += 1
                            SimpleFeedback.shared.success += 1
                            SimpleFeedback.shared.show("Ajouté à « \(p.name) »", icon: "checkmark.circle.fill")
                        }
                    }
                }
                Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    player.playNext([track.id])
                    SimpleFeedback.shared.success += 1
                    SimpleFeedback.shared.show("« \(track.title) » sera lu ensuite", icon: "text.line.first.and.arrowtriangle.forward")
                }
                Divider()
                Button("Modifier les infos du titre", systemImage: "pencil") { editArt = true }
                Button("Supprimer de la bibliothèque", systemImage: "trash", role: .destructive) {
                    SimpleFeedback.shared.remove([track.id], label: "« \(track.title) » supprimé", library: library)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.primary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .tint(Color.primary)
            .accessibilityLabel("Options")
        }
        .padding(.vertical, number == nil ? 6 : 11)
        .overlay(alignment: .bottom) {
            SimpleStyle.line.frame(height: 0.5).padding(.leading, number == nil ? 58 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { SimpleSource.set(source); player.play(ids: queue, startAt: track.id) }
        .sheet(isPresented: $editArt) { SimpleEditSheet(target: .track(track.id)) }
        // Caché pendant les 5 secondes où l'on peut encore annuler la suppression.
        .opacity(SimpleFeedback.shared.isHidden(track.id) ? 0 : 1)
        .frame(height: SimpleFeedback.shared.isHidden(track.id) ? 0 : nil)
        .clipped()
        .animation(.easeInOut(duration: 0.25), value: SimpleFeedback.shared.isHidden(track.id))
    }
}

// MARK: Album, artiste

/// En-tête des pages poussées : retour à gauche (le geste de glisser marche aussi).
struct SimpleBackHeader: View {
    var title = ""
    var menu: AnyView? = nil
    /// Faux tant que rien ne passe dessous : l'en-tête reste noir et transparent, comme Sonora.
    var showsBar = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Button { dismiss() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 22, weight: .medium))
                    Text("Retour").font(.system(size: 20))
                }
            }
            .foregroundStyle(.blue)
            Spacer()
            Text(title).font(.headline).lineLimit(1)
            Spacer()
            if let menu {
                menu.foregroundStyle(.blue).frame(minWidth: 70, alignment: .trailing)
            } else {
                Color.clear.frame(width: 70, height: 1)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 18)
        .frame(height: 44)
        // La barre translucide de Sonora : le contenu passe derrière, flouté, avec un trait fin dessous.
        .background {
            Rectangle().fill(.bar).ignoresSafeArea(edges: .top)
                .opacity(showsBar ? 1 : 0)
        }
        .overlay(alignment: .bottom) { SimpleStyle.line.frame(height: 1 / 3).opacity(showsBar ? 1 : 0) }
        .animation(.easeOut(duration: 0.2), value: showsBar)
    }
}

struct SimpleAlbumView: View {
    let albumID: String
    @Environment(\.dismiss) private var dismissPage
    @State private var editCover = false
    @State private var scrolled = false
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        Group {
            if let a = library.album(albumID) {
                ScrollView {
                    VStack(spacing: 0) {
                        GlowArtwork(track: a.cover, animated: true, glow: 10, strength: 0.3)
                            .frame(width: 200, height: 200)
                            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -2 } action: { scrolled = $0 }
                        Text(a.title).font(.system(size: 36, weight: .bold)).multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.7)
                            .padding(.top, 18)
                        NavigationLink { SimpleArtistView(artistID: a.tracks[0].displayArtist.lowercased()) } label: {
                            Text(a.artist).font(.system(size: 19)).foregroundStyle(SimpleStyle.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                        SimplePlayButtons(ids: a.tracks.map(\.id), source: a.title).padding(.top, 26)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                                SimpleTrackRow(track: t, number: i + 1, queue: a.tracks.map(\.id), source: a.title)
                            }
                        }
                        .padding(.top, 14)
                        Text("\(songCount(a.tracks.count)), \(formatDuration(a.duration))")
                            .font(.footnote)
                            .foregroundStyle(SimpleStyle.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 14)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            } else {
                SimpleEmpty(icon: "square.stack", title: "Album introuvable", text: "")
            }
        }
        .scrollClipDisabled()
        .safeAreaInset(edge: .top, spacing: 0) {
            SimpleBackHeader(menu: library.album(albumID).map { a in
                AnyView(Menu {
                    Button("Modifier l’album", systemImage: "pencil") { editCover = true }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 22))
                })
            }, showsBar: scrolled)
        }
        .background(SimpleStyle.bg)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $editCover) {
            SimpleEditSheet(target: .album(albumID), onAlbumRenamed: { _ in dismissPage() })
        }
    }
}

struct SimplePlayButtons: View {
    let ids: [UUID]
    var source = SimpleSource.library
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 32) {
            button("Lire", "play.fill") { SimpleSource.set(source); player.play(ids: ids, shuffled: false) }
            button("Aléatoire", "shuffle") { SimpleSource.set(source); player.play(ids: ids, shuffled: true) }
        }
        .disabled(ids.isEmpty)
    }

    private func button(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 40) {
                Text(title)
                Image(systemName: icon)
            }
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.blue)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 12).fill(SimpleStyle.button))
        }
        .buttonStyle(.plain)
    }
}

struct SimpleArtistView: View {
    let artistID: String
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if let a = library.artist(artistID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(a.name).font(.system(size: 32, weight: .bold))
                        SimplePlayButtons(ids: a.tracks.map(\.id), source: a.name)
                        if !a.albums.isEmpty {
                            Text("Albums").font(.title3.bold()).padding(.top, 6)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 18) {
                                ForEach(a.albums) { al in
                                    NavigationLink { SimpleAlbumView(albumID: al.id) } label: {
                                        VStack(spacing: 3) {
                                            ArtworkView(track: al.cover, animated: false, cornerRadius: 4, bordered: false)
                                                .aspectRatio(1, contentMode: .fit)
                                                .padding(.bottom, 5)
                                            Text(al.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                            if al.year > 0 {
                                                Text(verbatim: "\(al.year)").font(.subheadline).foregroundStyle(SimpleStyle.secondary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Text("Titres").font(.title3.bold()).padding(.top, 6)
                        LazyVStack(spacing: 0) {
                            ForEach(a.tracks) { t in SimpleTrackRow(track: t, number: nil, queue: a.tracks.map(\.id), source: a.name) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            } else {
                SimpleEmpty(icon: "music.mic", title: "Artiste introuvable", text: "")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { SimpleBackHeader() }
        .background(SimpleStyle.bg)
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: Import

/// Les fichiers choisis, à vérifier avant d'enregistrer (et le nom de l'album, pour un nouvel album).
struct SimpleImportReview: View {
    let urls: [URL]
    let mode: SimpleImportMode
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var albumTitle = ""
    @State private var albumArtist = ""
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Annuler") { dismiss() }
                Spacer()
                Text(urls.count == 1 ? "1 fichier choisi" : "\(urls.count) fichiers choisis").font(.headline)
                Spacer()
                Button("Enregistrer") { save() }.fontWeight(.semibold).disabled(saving)
            }
            .foregroundStyle(.tint)
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if mode == .album {
                        VStack(spacing: 0) {
                            TextField("Titre de l’album", text: $albumTitle).padding(12)
                            SimpleStyle.line.frame(height: 0.5)
                            TextField("Artiste", text: $albumArtist).padding(12)
                        }
                        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.18)))
                        .padding(.bottom, 18)
                    }
                    Label("Titres à ajouter", systemImage: "plus.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.bottom, 8)
                    ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                        HStack(spacing: 12) {
                            Image(systemName: "music.note")
                                .frame(width: 40, height: 40)
                                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.18)))
                            Text(u.deletingPathExtension().lastPathComponent).lineLimit(1)
                            Spacer()
                            Text("\(i + 1)").foregroundStyle(SimpleStyle.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .foregroundStyle(.primary)
    }

    private func save() {
        saving = true
        let title = albumTitle.trimmingCharacters(in: .whitespaces)
        let artist = albumArtist.trimmingCharacters(in: .whitespaces)
        Task {
            let before = Set(library.tracks.map(\.id))
            await library.importFiles(urls)
            let added = library.tracks.filter { !before.contains($0.id) }
            if mode == .album, !title.isEmpty {
                for t in added {
                    library.fillInfo(t.id, album: title, year: nil, trackNumber: nil, artist: artist.isEmpty ? nil : artist)
                }
            }
            library.message = added.count == 1 ? "1 titre importé" : "\(added.count) titres importés"
            dismiss()
        }
    }
}

// MARK: Playlists

struct SimplePlaylistsView: View {
    @Environment(Library.self) private var library
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.blue)
                    Spacer()
                    Button { name = ""; naming = true } label: { Image(systemName: "plus") }
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.blue)
                        .accessibilityLabel("Nouvelle playlist")
                }
                .padding(.top, 6)
                Text("Playlists").font(.system(size: 32, weight: .bold)).padding(.top, 8)
                if library.playlists.isEmpty {
                    SimpleEmpty(icon: "music.note.list", title: "Aucune playlist",
                                text: "Regroupe tes sons préférés pour chaque moment.",
                                actionTitle: "Nouvelle playlist", action: { name = ""; naming = true })
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(library.playlists) { p in
                            NavigationLink { SimplePlaylistView(playlistID: p.id) } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(track: p.trackIDs.first.flatMap { library.track($0) }, animated: false,
                                                small: true, cornerRadius: 6, bordered: false)
                                        .frame(width: 66, height: 66)
                                    Text(p.name).font(.title3.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SimpleStyle.secondary)
                                }
                                .padding(.vertical, 8)
                                .overlay(alignment: .bottom) { SimpleStyle.line.frame(height: 0.5).padding(.leading, 78) }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    let name = p.name, ids = p.trackIDs
                                    library.deletePlaylist(p.id)
                                    SimpleFeedback.shared.show("Playlist « \(name) » supprimée", icon: "trash") {
                                        _ = library.createPlaylist(name: name, trackIDs: ids)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(SimpleStyle.bg)
        .toolbar(.hidden, for: .navigationBar)
        .alert("Nouvelle playlist", isPresented: $naming) {
            TextField("Nom", text: $name)
            Button("Créer") {
                let n = name.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { _ = library.createPlaylist(name: n) }
            }
            Button("Annuler", role: .cancel) {}
        }
    }
}

struct SimplePlaylistView: View {
    let playlistID: UUID
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if let p = library.playlist(playlistID) {
                let tracks = p.trackIDs.compactMap { library.track($0) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(p.name).font(.system(size: 32, weight: .bold))
                        SimplePlayButtons(ids: tracks.map(\.id), source: p.name)
                        if tracks.isEmpty {
                            SimpleEmpty(icon: "music.note", title: "Playlist vide",
                                        text: "Ajoute des titres avec le bouton ⋯ d’un titre.")
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(tracks) { t in SimpleTrackRow(track: t, number: nil, queue: tracks.map(\.id), source: p.name) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            } else {
                SimpleEmpty(icon: "music.note.list", title: "Playlist introuvable", text: "")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { SimpleBackHeader() }
        .background(SimpleStyle.bg)
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: Lecteur plein écran

struct SimplePlayerSheet: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var volume = VolumeModel()
    @AppStorage(SimpleSource.key) private var source = SimpleSource.library

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        VStack(spacing: 0) {
            Capsule().fill(SimpleStyle.grabber).frame(width: 40, height: 5).frame(height: 24)
            // Comme Sonora : d'où vient la lecture (Bibliothèque, album, artiste, playlist).
            Text(source.isEmpty ? SimpleSource.library : source)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 40)
                .frame(height: 44)
            if showQueue {
                SimpleQueue(close: { withAnimation(.easeInOut(duration: 0.25)) { showQueue = false } })
                    .transition(.opacity)
            } else if showLyrics, let t {
                SimpleLyrics(track: t)
                    .transition(.opacity)
            } else {
                ArtworkView(track: t, animated: true, cornerRadius: 0, bordered: false)
                    .aspectRatio(1, contentMode: .fit)
                    .clipped()
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                    .padding(.horizontal, 45)
                    .padding(.top, 6)
                Text(t?.title ?? "").font(.system(size: 22, weight: .bold)).lineLimit(1)
                    .frame(height: 30)
                    .zIndex(1)
                    .padding(.top, 14)
                    .padding(.horizontal, 24)
                Text(t?.displayArtist ?? "").font(.system(size: 17)).foregroundStyle(Color(white: 0.5)).lineLimit(1)
                    .frame(height: 22)
                    .padding(.top, 8)
                    .padding(.horizontal, 24)
                Spacer(minLength: 16)
            }
            SimpleScrubber()
            HStack(spacing: 0) {
                Button { player.setShuffle(!player.shuffle) } label: {
                    Image(systemName: "shuffle").font(.system(size: 16))
                        .foregroundStyle(player.shuffle ? Color.blue : Color(white: 0.5))
                        .frame(width: 68, height: 60)
                }
                .accessibilityLabel("Aléatoire")
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 24)).frame(width: 75, height: 60)
                }
                .accessibilityLabel("Précédent")
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40))
                        .frame(width: 75, height: 60)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 24)).frame(width: 75, height: 60)
                }
                .accessibilityLabel("Suivant")
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 16))
                        .foregroundStyle(player.repeatMode == .off ? Color(white: 0.5) : Color.blue)
                        .frame(width: 68, height: 60)
                }
                .accessibilityLabel("Répéter")
            }
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .padding(.top, 15)
            SimpleVolume(model: volume).padding(.top, 21)
            HStack(spacing: 44) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle(); if showLyrics { showQueue = false } }
                } label: {
                    Image(systemName: "quote.bubble").font(.system(size: 20))
                        .foregroundStyle(showLyrics ? Color.blue : Color(white: 0.5))
                        .frame(width: 24, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Paroles")
                RoutePicker(tint: .systemBlue).frame(width: 24, height: 24).frame(height: 44)
                SimpleSpeedMenu()
                Button { withAnimation(.easeInOut(duration: 0.25)) { showQueue.toggle(); if showQueue { showLyrics = false } } } label: {
                    Image(systemName: "list.triangle").font(.system(size: 20))
                        .foregroundStyle(showQueue ? Color.blue : Color(white: 0.5))
                        .frame(width: 24, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("À suivre")
            }
            .padding(.top, 13)
            .padding(.bottom, 17)
        }
        .background(alignment: .topLeading) {
            // Le contrôle de volume d'iOS, invisible : il servait de « pilule » sombre au milieu du lecteur.
            HiddenVolumeView(model: volume)
                .frame(width: 1, height: 1)
                .clipped()
                .opacity(0.001)
                .offset(x: -50, y: -50)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background {
            // Le fond gris avec les couleurs de la pochette en halo flou, comme le lecteur d'autrefois.
            ZStack {
                // Un gris un peu transparent (on devine la page dessous), éclairé par les couleurs
                // de la pochette autour du titre, comme sur la capture de Sonora.
                LinearGradient(colors: [SimpleStyle.sheet.opacity(0.9), SimpleStyle.sheet.opacity(0.82), SimpleStyle.sheetLow.opacity(0.88)],
                               startPoint: .top, endPoint: .bottom)
                ArtworkView(track: t, animated: false, small: true, cornerRadius: 0, bordered: false)
                    .frame(width: 520, height: 300)
                    .blur(radius: 70)
                    .opacity(0.55)
                    .offset(y: 90)
                    .animation(.easeInOut(duration: 0.6), value: t?.id)
            }
            .ignoresSafeArea()
        }
        .foregroundStyle(.primary)
        .onChange(of: player.currentID) { _, id in if id == nil { dismiss() } }
    }
}

/// Les paroles dans le lecteur : centrées, la ligne chantée en blanc, les autres estompées,
/// et le texte monte en douceur pour garder la ligne chantée au milieu.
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
                        .font(.subheadline).foregroundStyle(SimpleStyle.secondary)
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
        }
        .onChange(of: track.id) { _, _ in notFound = false }
    }

    private func synced(_ lines: [LyricLine]) -> some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !player.isPlaying)) { _ in
            let _ = player.currentTime
            let now = player.liveTime + 0.15
            let active = lines.lastIndex { $0.time <= now } ?? -1
            AppleLyricsStack(lines: lines, active: active)
        }
    }

    /// La pochette à gauche avec son halo, le titre, l'artiste et le temps.
    private var header: some View {
        HStack(spacing: 14) {
            GlowArtwork(track: track, animated: false, glow: 10, strength: 0.3)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(track.displayArtist).font(.system(size: 15)).foregroundStyle(SimpleStyle.secondary).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("\(formatTime(player.liveTime)) / \(formatTime(player.duration))")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(SimpleStyle.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 4)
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
        let found = await LyricsService.search(title: track.title, artist: track.artist, duration: track.duration)
        searching = false
        if let found { library.setLyrics(id, found) } else { notFound = true }
    }
}

/// Une ligne qui s'illumine lettre par lettre pendant qu'elle est chantée, avec sa lueur.
struct SimpleGlowLine: View {
    let text: String
    let start: Double
    let end: Double
    let active: Bool
    let past: Bool
    @Environment(Player.self) private var player
    @State private var height: CGFloat = 0

    private let size: CGFloat = 33

    var body: some View {
        label
            .foregroundStyle(Color.white.opacity(active ? 0.45 : 0.3))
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
            .scaleEffect(active ? 1 : 0.985, anchor: .leading)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: active)
            .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text).font(.system(size: size, weight: .bold)).lineSpacing(4)
    }

    private var rows: Int {
        max(1, Int(((height + 4) / (size * 1.2 + 4)).rounded()))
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

/// La vitesse : Slowed, Normal, Speed up ou Nightcore. Un menu iOS classique, l'icône passe en bleu si elle est changée.
struct SimpleSpeedMenu: View {
    @Environment(Player.self) private var player

    private let choices: [(String, SoundEffect, String)] = [
        ("Slowed", .slowed, "tortoise"),
        ("Normal", .original, "circle"),
        ("Speed up", .spedUp, "hare"),
        ("Nightcore", .nightcore, "bolt"),
    ]

    var body: some View {
        let current = SoundEffect.speedGroup.contains(player.effect) ? player.effect : .original
        Menu {
            Picker("Vitesse", selection: Binding(get: { current }, set: { player.setEffect($0) })) {
                ForEach(choices, id: \.0) { c in
                    Label(c.0, systemImage: c.2).tag(c.1)
                }
            }
        } label: {
            Image(systemName: current == .original ? "gauge.with.dots.needle.50percent"
                  : current == .slowed ? "gauge.with.dots.needle.0percent" : "gauge.with.dots.needle.100percent")
                .font(.system(size: 20))
                .foregroundStyle(current == .original ? Color(white: 0.5) : Color.blue)
                .frame(width: 24, height: 44)
        }
        .symbolEffect(.bounce, value: player.effect)
        .sensoryFeedback(.selection, trigger: player.effect)
        .accessibilityLabel("Vitesse")
    }
}

/// « En lecture » puis « À suivre », comme le lecteur classique.
struct SimpleQueue: View {
    var close: () -> Void
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("En lecture").font(.headline).padding(.top, 14)
                if let t {
                    HStack(spacing: 12) {
                        ArtworkView(track: t, animated: false, small: true, cornerRadius: 3, bordered: false).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).lineLimit(1)
                            Text(t.displayArtist).font(.footnote).foregroundStyle(SimpleStyle.secondary).lineLimit(1)
                        }
                    }
                }
                if !player.upNext.isEmpty {
                    HStack {
                        Text("À suivre dans la file :").font(.headline)
                        Spacer()
                        Button("Effacer") { player.clearUpNext() }
                            .foregroundStyle(SimpleStyle.secondary)
                    }
                    .padding(.top, 14)
                    ForEach(player.upNext, id: \.self) { id in queueRow(id) }
                }
                HStack {
                    Text(t.map { $0.album.isEmpty ? "À suivre :" : "À suivre de \($0.album) :" } ?? "À suivre :")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button { player.cycleRepeat() } label: {
                        Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                            .foregroundStyle(player.repeatMode == .off ? SimpleStyle.secondary : Color.blue)
                    }
                    Button { player.setShuffle(!player.shuffle) } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffle ? Color.blue : SimpleStyle.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
                ForEach(player.upcomingInQueue.map { player.queue[$0] }, id: \.self) { id in queueRow(id) }
            }
            .padding(.horizontal, 22)
        }
        .overlay(alignment: .topLeading) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 20, weight: .regular)) }
                .buttonStyle(.plain)
                .padding(.leading, 22)
                .padding(.top, -30)
                .accessibilityLabel("Fermer la file")
        }
    }
}

extension SimpleQueue {
    @ViewBuilder func queueRow(_ id: UUID) -> some View {
        if let n = library.track(id) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title).lineLimit(1)
                    Text(n.displayArtist).font(.footnote).foregroundStyle(SimpleStyle.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "line.3.horizontal").foregroundStyle(SimpleStyle.secondary)
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { SimpleStyle.line.frame(height: 0.5) }
            .contentShape(Rectangle())
            .onTapGesture {
                if let i = player.queue.firstIndex(of: id) { player.jump(toQueueIndex: i) }
            }
        }
    }
}

/// Barre de progression avec un rond blanc, et les temps dessous.
/// Une barre comme le UISlider d'iOS : piste de 4 pt, rond de 17 pt, on tire le rond depuis là où il est
/// (le doigt ne le fait pas sauter), et il suit le doigt en continu.
struct SimpleSlider: View {
    var value: Double              // 0…1
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void = { _ in }
    @State private var start: Double?
    @State private var live: Double?

    var body: some View {
        GeometryReader { g in
            let thumb: CGFloat = 17
            let usable = max(1, g.size.width - thumb)
            let v = min(1, max(0, live ?? value))
            let x = usable * v
            ZStack(alignment: .leading) {
                Capsule().fill(SimpleStyle.dynRGB((60, 59, 63), (209, 209, 214))).frame(height: 4)
                Capsule().fill(SimpleStyle.dyn(1, 0.3)).frame(width: x + thumb / 2, height: 4)
                Circle().fill(.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    if start == nil { start = v }
                    let n = min(1, max(0, (start ?? v) + Double(d.translation.width / usable)))
                    live = n
                    onChange(n)
                }
                .onEnded { _ in
                    if let l = live { onEnd(l) }
                    start = nil
                    live = nil
                })
        }
    }
}

struct SimpleScrubber: View {
    @Environment(Player.self) private var player
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || dragValue != nil)) { _ in
            let dur = max(player.duration, 1)
            let value = dragValue ?? min(player.liveTime, dur)
            VStack(spacing: 0) {
                SimpleSlider(value: value / dur,
                             onChange: { dragValue = $0 * dur },
                             onEnd: { player.seek(to: $0 * dur); dragValue = nil })
                    .frame(height: 20)
                    .padding(.horizontal, 32)
                HStack {
                    Text(formatTime(value))
                    Spacer()
                    Text("- " + formatTime(max(0, dur - value)))
                }
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(height: 16)
                .padding(.leading, 19)
                .padding(.trailing, 16)
            }
        }
    }
}

struct SimpleVolume: View {
    let model: VolumeModel

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "speaker.fill").font(.system(size: 16))
                .frame(width: 11, alignment: .leading)
                .padding(.trailing, 23)
            SimpleSlider(value: Double(model.volume),
                         onChange: { v in model.holding = true; model.set(Float(v)) },
                         onEnd: { _ in model.release() })
                // Les boutons de l'iPhone font glisser le rond doucement, sans à-coup.
                .animation(model.holding ? nil : .easeOut(duration: 0.25), value: model.volume)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 16))
                .frame(width: 24, alignment: .trailing)
                .padding(.leading, 21)
        }
        .foregroundStyle(.primary)
        .frame(height: 30)
        .padding(.leading, 18)
        .padding(.trailing, 15)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(model.volume * 100)) %")
    }
}

/// Les paroles synchronisées comme Apple Music : la ligne chantée se place au tiers haut,
/// les lignes suivantes la rejoignent en cascade (chacune un peu après l'autre), les autres sont
/// estompées et floutées selon la distance. On peut faire défiler au doigt ; ça se recale après 3 s.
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
            let anchor: CGFloat = 64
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
                        .blur(radius: browsing || i == active ? 0 : min(5, 2.6 + CGFloat(abs(d) - 1) * 0.9))
                        .offset(x: side, y: base + top(of: i))
                        // La cascade : les lignes du dessous partent chacune un peu plus tard.
                        .animation(browsing ? nil : .spring(response: 0.62, dampingFraction: 0.86)
                                    .delay(d > 0 ? min(Double(d), 8) * 0.045 : 0), value: active)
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
