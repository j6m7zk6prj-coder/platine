import SwiftUI
import UniformTypeIdentifiers

/// Structure de l'app : onglets, mini-lecteur, feuilles partagées.
struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(UIState.self) private var ui
    @Environment(\.scenePhase) private var phase
    /// Le mini-lecteur s'agrandit en lecteur plein écran (et s'y referme en glissant vers le bas).
    @Namespace private var playerZoom

    var body: some View {
        @Bindable var ui = ui
        tabs(selection: $ui.selectedTab)
        .overlay(alignment: .top) { Banner() }
        .modifier(PlayerPresenter(isPresented: $ui.showPlayer, namespace: playerZoom, sourceID: "miniPlayer-\(ui.selectedTab)"))
        .environment(\.playerZoomNamespace, playerZoom)
        .sheet(item: $ui.editing) { target in
            ArtworkEditor(trackID: target.id)
        }
        .sheet(item: $ui.editingInfo) { target in
            TrackInfoEditor(trackID: target.id)
        }
        .sheet(item: $ui.addToPlaylist) { target in
            AddToPlaylistSheet(target: target)
        }
        .fileImporter(isPresented: $ui.importing, allowedContentTypes: [.audio, .lrc], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await library.importFiles(urls) }
            }
        }
        // Un son partagé depuis une autre app (Telegram, WhatsApp, Fichiers…) : il entre dans
        // la bibliothèque, se complète tout seul (album, pochette, paroles) et se lance.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            Task {
                // Déjà rangé par l'import automatique du dossier Platine : rien à refaire.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                let before = Set(library.tracks.map(\.id))
                await library.importFiles([url])
                // Une copie temporaire laissée par iOS dans Documents/Inbox n'est plus utile.
                if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
                if let added = library.tracks.first(where: { !before.contains($0.id) }) {
                    player.play(ids: [added.id])
                }
            }
        }
        .task {
            if settings.autoImport { await library.scanInbox() }
            // Chaque nouvel import est complété tout seul (album, pochette, paroles).
            let lib = library
            library.onImported = { added, all in
                MainActor.assumeIsolated { ImportEnricher.shared.handle(added, all: all, library: lib) }
            }
            // En arrière-plan : les paroles, l'album et la pochette qui manquent encore.
            Task { await TrackEnricher.fillLibrary(library) }
            // Les pochettes animées de l'écran verrouillé sont préparées pendant que l'app est ouverte
            // (iOS ne permet pas de le faire une fois l'iPhone verrouillé).
            // Seulement les 4 pochettes animées écoutées le plus récemment, et après un moment :
            // l'encodage vidéo est lourd, il ne doit jamais ralentir l'app (Mode voyage prépare tout le reste).
            if settings.lockScreenAnimation {
                try? await Task.sleep(for: .seconds(6))
                player.warmUpcomingLockArtwork()
                let recent = library.tracks
                    .filter { library.motion($0) != nil }
                    .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
                    .prefix(12)
                for t in recent {
                    if let m = library.motion(t) {
                        LockScreenArtwork.shared.warm(source: m.url, kind: m.kind)
                    }
                }
            }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active, settings.autoImport { Task { await library.scanInbox() } }
            // De retour dans l'app : on prépare les pochettes animées de l'écran verrouillé qui manquent.
            if newPhase == .active { player.warmUpcomingLockArtwork() }
        }
        .onChange(of: library.artworkRevision) { _, _ in
            player.updateNowPlaying()
        }
    }
}

extension RootView {
    /// iOS 26 et plus : la barre d'onglets en Liquid Glass de Musique — elle se rétracte quand on fait défiler,
    /// le mini-lecteur vit juste au-dessus (et se loge dedans quand elle est rétractée), Recherche est à part.
    @ViewBuilder func tabs(selection: Binding<Int>) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            TabView(selection: selection) {
                Tab("Accueil", systemImage: "house.fill", value: 0) {
                    NavigationStack { HomeView() }
                }
                Tab("Découvrir", systemImage: "play.rectangle.on.rectangle.fill", value: 4) {
                    NavigationStack { FeedView() }
                }
                Tab("Bibliothèque", systemImage: "square.stack.fill", value: 1) {
                    NavigationStack { LibraryHomeView() }
                }
            }
            // Comme Musique : le mini-lecteur est posé sur la barre d'onglets par iOS lui-même.
            // Il ne bouge plus quand on fait défiler ou qu'on change de page. Pas dans Découvrir (plein écran).
            .modifier(PlayerAccessory(enabled: selection.wrappedValue != 4) { ui.openPlayer() })
            // La barre et le mini-lecteur gardent toujours la même taille et la même place.
            .tabBarMinimizeBehavior(.never)
        } else {
            legacyTabs(selection: selection)
        }
        #else
        legacyTabs(selection: selection)
        #endif
    }

    @ViewBuilder func legacyTabs(selection: Binding<Int>) -> some View {
        TabView(selection: selection) {
            NavigationStack { HomeView() }
                .modifier(MiniPlayerInset(tab: 0))
                .tabItem { Label("Accueil", systemImage: "house.fill") }
                .tag(0)
            NavigationStack { FeedView() }
                .tabItem { Label("Découvrir", systemImage: "play.rectangle.on.rectangle.fill") }
                .tag(4)
            NavigationStack { LibraryHomeView() }
                .modifier(MiniPlayerInset(tab: 1))
                .tabItem { Label("Bibliothèque", systemImage: "square.stack.fill") }
                .tag(1)
        }
    }
}

#if compiler(>=6.2)
/// Le mini-lecteur de Musique sur iOS 26 : il est posé sur la barre d'onglets (le verre est fourni par iOS).
/// Barre rétractée : il se réduit à la pochette, au titre et à Lecture.
@available(iOS 26.0, *)
struct AccessoryPlayer: View {
    var onOpen: () -> Void
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(UIState.self) private var ui
    @State private var dragY: CGFloat = 0
    /// Glisser à gauche ou à droite : morceau suivant ou précédent.
    @State private var dragX: CGFloat = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        let inline = placement == .inline
        HStack(spacing: 10) {
            // Pochette en carré arrondi, comme Musique : assez petite et assez loin du bord
            // pour rester entièrement à l'intérieur de la pilule (rien ne dépasse du verre).
            let side: CGFloat = inline ? 24 : 30
            let corner: CGFloat = inline ? 6 : 7
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color.white.opacity(0.12))
                if let t {
                    ArtworkView(track: t, animated: false, small: true, cornerRadius: corner, bordered: false)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.42, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .id(t?.id)
            VStack(alignment: .leading, spacing: 0) {
                Text(t?.title ?? "À l’arrêt").font(.subheadline.weight(.semibold)).lineLimit(1)
                if !inline, let t {
                    Text(t.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
            }
            .disabled(t == nil)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            if !inline {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 17))
                        .frame(width: 36, height: 36)
                }
                .disabled(t == nil)
                .accessibilityLabel("Suivant")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, inline ? 10 : 12)
        .padding(.trailing, 10)
        .contentShape(Rectangle())
        .onTapGesture { if t != nil { onOpen() } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ui.pillFrame = $0 }
        // Glisse la pilule vers le bas : la lecture s'arrête ; à gauche ou à droite : suivant ou précédent.
        .offset(x: dragX, y: dragY)
        .opacity(1 - Double(min(dragY, 60)) / 90 - Double(min(abs(dragX), 80)) / 200)
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { g in
                    guard t != nil else { return }
                    if abs(g.translation.width) > abs(g.translation.height) {
                        dragX = g.translation.width * 0.4
                    } else if g.translation.height > 0 {
                        dragY = min(g.translation.height * 0.6, 40)
                    }
                }
                .onEnded { g in
                    if t != nil {
                        if dragX != 0 {
                            if g.translation.width < -60 || g.predictedEndTranslation.width < -180 { player.next() }
                            else if g.translation.width > 60 || g.predictedEndTranslation.width > 180 { player.previous() }
                        } else if g.translation.height > 35 || g.predictedEndTranslation.height > 120 {
                            player.quit()
                        }
                    }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0; dragX = 0 }
                }
        )
        .sensoryFeedback(trigger: player.currentID == nil) { _, stopped in
            stopped && settings.haptics ? .impact(weight: .medium) : nil
        }
        .animation(.smooth(duration: 0.3), value: t?.id)
    }
}
#endif

#if compiler(>=6.2)
@available(iOS 26.0, *)
struct PlayerAccessory: ViewModifier {
    let enabled: Bool
    var open: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: enabled) { AccessoryPlayer(onOpen: open) }
        } else {
            content.tabViewBottomAccessory { AccessoryPlayer(onOpen: open) }
        }
    }
}
#endif

/// Place le mini-lecteur au-dessus de la barre d'onglets.
struct MiniPlayerInset: ViewModifier {
    var tab = 0
    @Environment(UIState.self) private var ui
    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom) {
            MiniPlayer(zoomID: "miniPlayer-\(tab)") { ui.openPlayer() }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .animation(.spring(response: 0.5, dampingFraction: 0.82), value: player.currentID)
        }
    }
}

/// Bandeau de confirmation en haut de l'écran.
struct Banner: View {
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if library.isImporting {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Import en cours…").font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassCapsule()
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if let message = library.message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .glassCapsule()
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if library.message == message { library.message = nil }
                    }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: library.message)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: library.isImporting)
        .allowsHitTesting(false)
    }
}


// MARK: - Ouverture du lecteur façon Musique

private struct PlayerZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var playerZoomNamespace: Namespace.ID? {
        get { self[PlayerZoomNamespaceKey.self] }
        set { self[PlayerZoomNamespaceKey.self] = newValue }
    }
}

/// Le mini-lecteur sert de point de départ : le lecteur en sort en s'agrandissant.
struct PlayerZoomSource: ViewModifier {
    var id = "miniPlayer-0"
    @Environment(\.playerZoomNamespace) private var namespace

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let namespace {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
        } else {
            content
        }
    }
}

/// iOS 18 et plus : le lecteur sort du mini-lecteur et y rentre quand tu le glisses vers le bas,
/// en suivant ton doigt (comme Musique). Avant iOS 18 : feuille classique.
struct PlayerPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let namespace: Namespace.ID
    /// La pilule de l'onglet affiché : le lecteur en sort et s'y referme.
    var sourceID = "miniPlayer-0"

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Le lecteur monte du bas et redescend en entier, comme dans Musique (plus de zoom qui rétrécit).
            content.fullScreenCover(isPresented: $isPresented) {
                DraggablePlayer()
            }
        } else {
            content.sheet(isPresented: $isPresented) {
                NowPlayingView()
                    .environment(\.colorScheme, .dark)
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(40)
                    .presentationBackground(.black)
            }
        }
    }
}

/// Le lecteur plein écran qu'on referme en le faisant glisser vers le bas, comme dans Musique :
/// il descend en gardant toute sa largeur (au lieu de rétrécir sur les côtés), puis rejoint la pilule.
struct DraggablePlayer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(UIState.self) private var ui
    @State private var drag: CGFloat = 0
    @State private var tracking = false
    /// 0 = replié dans la pilule, 1 = plein écran.
    @State private var open: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            // Contenu visible tant que la carte est grande ; il ne s'efface qu'à la toute fin, dans la pilule.
            let contentAlpha = Double(min(1, max(0, (open - 0.12) / 0.3)))
            NowPlayingView()
                .environment(\.colorScheme, .dark)
                .overlay(alignment: .top) { Grabber() }
                .opacity(contentAlpha)
                .offset(y: drag)
                .mask {
                    PlayerCardMask(open: open, drag: drag, pill: ui.pillFrame)
                        .ignoresSafeArea()
                }
                // La pilule elle-même, qui apparaît quand la carte la rejoint (pas de zone floue entre les deux).
                .overlay {
                    PlayerCardMask(open: open, drag: drag, pill: ui.pillFrame, fill: true)
                        .opacity(1 - contentAlpha)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 14, coordinateSpace: .global)
                        .onChanged { g in
                            // Depuis le haut du lecteur (pochette, titre), et seulement vers le bas.
                            if !tracking {
                                guard g.startLocation.y < h * 0.45,
                                      g.translation.height > 0,
                                      abs(g.translation.height) > abs(g.translation.width) * 1.3 else { return }
                                tracking = true
                            }
                            drag = max(0, g.translation.height)
                        }
                        .onEnded { g in
                            guard tracking else { return }
                            tracking = false
                            if g.translation.height > h * 0.18 || g.predictedEndTranslation.height > h * 0.4 {
                                close()
                            } else {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { drag = 0 }
                            }
                        }
                )
        }
        // Le geste d'iOS (qui rétrécit la page) est remplacé par le nôtre.
        .interactiveDismissDisabled()
        .presentationBackground(.clear)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) { open = 1 }
        }
    }

    /// La carte rejoint la pilule (en se rétrécissant vers elle), puis se ferme.
    private func close() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
            open = 0
        } completion: {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { dismiss() }
        }
    }
}

/// La forme de la carte du lecteur : plein écran sans aucun arrondi au repos (bords nets),
/// coins arrondis quand on la tire, et pilule du mini-lecteur quand elle est repliée.
struct PlayerCardMask: View {
    var open: CGFloat
    var drag: CGFloat
    var pill: CGRect
    /// Vrai : dessine la pilule (verre sombre) au lieu de servir de masque.
    var fill = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let origin = g.frame(in: .global).origin
            // La vraie pilule mesurée à l'écran ; sinon sa place habituelle au-dessus des onglets.
            let p = pill.width > 40
                ? CGRect(x: pill.minX - origin.x, y: pill.minY - origin.y, width: pill.width, height: max(44, pill.height))
                : CGRect(x: 21, y: h - 139, width: w - 42, height: 48)
            let full = CGRect(x: 0, y: drag, width: w, height: h)
            let t = open
            let rect = CGRect(x: p.minX + (full.minX - p.minX) * t,
                              y: p.minY + (full.minY - p.minY) * t,
                              width: p.width + (full.width - p.width) * t,
                              height: p.height + (full.height - p.height) * t)
            // Au repos : 0 (l'écran fait ses propres coins). Tiré ou replié : arrondi, puis pilule.
            let cardCorner: CGFloat = min(40, drag * 0.8)
            // Pilule → carte : l'arrondi passe en douceur (bien arrondi pendant le trajet, net à l'arrivée).
            let radius = p.height / 2 * (1 - t) + cardCorner * t + 40 * 4 * t * (1 - t)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            Group {
                if fill {
                    shape.fill(.ultraThinMaterial).overlay(shape.fill(Color.black.opacity(0.25)))
                } else {
                    shape
                }
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// La petite barre en haut du lecteur : on le referme en glissant vers le bas.
struct Grabber: View {
    var body: some View {
        Capsule()
            .fill(.white.opacity(0.4))
            .frame(width: 38, height: 5)
            .padding(.top, 8)
            .allowsHitTesting(false)
    }
}
