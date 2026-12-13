import SwiftUI
import AVFoundation
import AVKit
import UniformTypeIdentifiers
import Combine

// Platine 17 : l'interface refaite comme Apple Music (iOS 26), au plus près.
// Valeurs relevées sur des captures d'iPhone 13 (390 × 844 pt) : marges de 32 pt dans le lecteur,
// barre de lecture de 7 pt, commandes à 88 / 195 / 302 pt, en-tête compact avec pochette de 72 pt…

// MARK: Couleurs et petits éléments

enum AM {
    /// Le rouge d'Apple Music.
    static let red = Color(red: 0.98, green: 0.18, blue: 0.28)
    /// Couleur d'accent relevée sur les captures (onglet actif, artiste) : le bleu système.
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    /// Fond sous la pochette d'un album (19/255).
    static let albumBackground = Color(white: 19 / 255)
    static let secondary = Color.white.opacity(0.55)
    static let separator = Color.white.opacity(0.14)
    static let rowArt: CGFloat = 48
}

/// Le petit « E » des morceaux explicites.
struct AMExplicit: View {
    var size: CGFloat = 11
    var body: some View {
        Text("E")
            .font(.system(size: size * 0.82, weight: .bold))
            .foregroundStyle(.black.opacity(0.9))
            .frame(width: size + 2, height: size + 2)
            .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            .accessibilityLabel("Explicite")
    }
}

/// Titre + « E » éventuel.
struct AMTitle: View {
    let text: String
    var explicit = false
    var font: Font = .system(size: 17)
    var badge: CGFloat = 13
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(font).lineLimit(1)
            if explicit { AMExplicitBadge(side: badge) }
        }
    }
}

/// Navigation entre les pages.
enum AMRoute: Hashable {
    case album(String)
    case artist(String)
    case playlist(UUID)
    case playlists, artists, albums, songs, favorites
}

/// Les piles de navigation des onglets (pour « Voir l'album » depuis le lecteur).
@MainActor @Observable
final class AMRouter {
    static let shared = AMRouter()
    var tab = 0
    var paths: [[AMRoute]] = [[], [], []]
    var showPlayer = false

    func open(_ route: AMRoute) {
        showPlayer = false
        let t = tab == 2 ? 1 : tab
        tab = t
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            paths[t].append(route)
        }
    }
}

// MARK: Racine : barre d'onglets Liquid Glass + mini lecteur

struct AMRoot: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var router = AMRouter.shared
    @State private var showSettings = false
    @Namespace private var zoom

    var body: some View {
        tabs
            .tint(AM.accent)
            .preferredColorScheme(.dark)
            .fullScreenCover(isPresented: $router.showPlayer) {
                AMPlayer()
                    .zoomTransition("amNowPlaying", in: zoom)
            }
            .sheet(isPresented: $showSettings) { AMSettings() }
            .background { SimpleChorusHaptics() }
            .sensoryFeedback(.success, trigger: SimpleFeedback.shared.success)
            .onChange(of: router.tab) { _, _ in
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            .environment(router)
            .task { await openDemoScreen() }
    }

    /// Mode démo : ouvre directement l'écran demandé (captures automatiques).
    private func openDemoScreen() async {
        guard DemoMode.active else { return }
        try? await Task.sleep(for: .milliseconds(600))
        let ids = library.tracks.map(\.id)
        let album = library.albums.first?.id
        switch DemoMode.screen {
        case "library": router.tab = 1
        case "search": router.tab = 2
        case "album":
            router.tab = 1
            if let album { router.paths[1] = [.album(album)] }
        case "player", "lyrics", "queue":
            SimpleSource.set("Pyramide 2")
            player.play(ids: ids, shuffled: DemoMode.screen == "queue")
            if DemoMode.screen == "queue", let first = ids.first { player.play(ids: ids, startAt: first, shuffled: true) }
            try? await Task.sleep(for: .milliseconds(500))
            player.seek(to: DemoMode.screen == "lyrics" ? 54 : 101)
            AMPlayer.initialMode = DemoMode.screen == "lyrics" ? .lyrics : (DemoMode.screen == "queue" ? .queue : .art)
            router.showPlayer = true
        default:
            if let first = ids.first { player.play(ids: ids, startAt: first, shuffled: false); player.pause() }
        }
    }

    private func stack<Content: View>(_ i: Int, @ViewBuilder _ root: () -> Content) -> some View {
        NavigationStack(path: $router.paths[i]) {
            root()
                .navigationDestination(for: AMRoute.self) { AMDestination(route: $0) }
        }
    }

    private var home: some View { stack(0) { AMHome(showSettings: $showSettings) } }
    private var libraryTab: some View { stack(1) { AMLibrary(showSettings: $showSettings) } }
    private var searchTab: some View { stack(2) { AMSearch() } }

    @ViewBuilder private var tabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            TabView(selection: $router.tab) {
                Tab("Accueil", systemImage: "house.fill", value: 0) { home }
                Tab("Bibliothèque", systemImage: "square.stack.fill", value: 1) { libraryTab }
                Tab("Recherche", systemImage: "magnifyingglass", value: 2, role: .search) { searchTab }
            }
            .tabViewBottomAccessory {
                AMMiniPlayer(zoom: zoom) { if player.currentID != nil { router.showPlayer = true } }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .overlay(alignment: .bottom) { SimpleToastBar().padding(.bottom, 130).padding(.horizontal, 10) }
        } else {
            legacyTabs
        }
        #else
        legacyTabs
        #endif
    }

    private var legacyTabs: some View {
        TabView(selection: $router.tab) {
            home.tabItem { Label("Accueil", systemImage: "house.fill") }.tag(0)
            libraryTab.tabItem { Label("Bibliothèque", systemImage: "square.stack.fill") }.tag(1)
            searchTab.tabItem { Label("Recherche", systemImage: "magnifyingglass") }.tag(2)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                SimpleToastBar()
                if player.currentID != nil {
                    AMMiniPlayer(zoom: zoom) { router.showPlayer = true }
                        .frame(height: 56)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 8)
                }
            }
            .padding(.bottom, 52)
        }
    }
}

struct AMDestination: View {
    let route: AMRoute
    var body: some View {
        switch route {
        case .album(let id): AMAlbumPage(albumID: id)
        case .artist(let id): AMArtistPage(artistID: id)
        case .playlist(let id): AMPlaylistPage(playlistID: id)
        case .playlists: AMPlaylistsList()
        case .artists: AMArtistsList()
        case .albums: AMAlbumsGrid()
        case .songs: AMSongsList(title: "Morceaux", favoritesOnly: false)
        case .favorites: AMSongsList(title: "Morceaux favoris", favoritesOnly: true)
        }
    }
}

// MARK: Mini lecteur

struct AMMiniPlayer: View {
    var zoom: Namespace.ID
    var open: () -> Void
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var taps = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        HStack(spacing: 9) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: 5, bordered: false)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .zoomSource("amNowPlaying", in: zoom)
            VStack(alignment: .leading, spacing: 0) {
                Text(t?.title ?? "Pas de lecture en cours").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let t { Text(t.displayArtist).font(.system(size: 15)).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { taps += 1; player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").resizable().scaledToFit()
                    .frame(width: 17, height: 20)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(t == nil)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            Button { taps += 1; player.next() } label: {
                Image(systemName: "forward.fill").resizable().scaledToFit()
                    .frame(width: 25, height: 14)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .disabled(t == nil)
            .accessibilityLabel("Suivant")
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

// MARK: Accueil

struct AMHome: View {
    @Binding var showSettings: Bool
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        let recent = recentAlbums
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if library.tracks.isEmpty {
                    SimpleEmpty(icon: "music.note", title: "Ta musique t’attend",
                                text: "Importe des morceaux depuis la Bibliothèque.")
                        .padding(.top, 120)
                } else {
                    if !recent.isEmpty { albumShelf("Écoutés récemment", recent) }
                    if !library.recentlyAdded.isEmpty { albumShelf("Ajoutés récemment", Array(library.recentlyAdded.prefix(12))) }
                    if !library.favorites.isEmpty { songsShelf("Tes favoris", Array(library.favorites.prefix(12))) }
                    if !library.recentlyPlayed.isEmpty { songsShelf("À réécouter", Array(library.recentlyPlayed.prefix(12))) }
                }
            }
            .padding(.bottom, 30)
        }
        .navigationTitle("Accueil")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
                    .accessibilityLabel("Réglages")
            }
        }
    }

    private var recentAlbums: [AlbumInfo] {
        var seen = Set<String>()
        var out: [AlbumInfo] = []
        let byKey = Dictionary(library.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for t in library.recentlyPlayed {
            let key = t.albumKey
            guard !seen.contains(key) else { continue }
            if let a = byKey.values.first(where: { $0.tracks.contains { $0.id == t.id } }) {
                seen.insert(key); out.append(a)
            }
            if out.count >= 12 { break }
        }
        return out
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 22, weight: .bold))
            Image(systemName: "chevron.right").font(.system(size: 17, weight: .bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
    }

    private func albumShelf(_ title: String, _ albums: [AlbumInfo]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(albums) { a in
                        NavigationLink(value: AMRoute.album(a.id)) { AMAlbumCell(album: a, size: 170) }
                            .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    private func songsShelf(_ title: String, _ tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(title)
            ScrollView(.horizontal) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(56), spacing: 0), count: 4), spacing: 16) {
                    ForEach(tracks) { t in
                        AMSongRow(track: t, queue: tracks.map(\.id), source: title, showArt: true)
                            .frame(width: 320)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

struct AMAlbumCell: View {
    let album: AlbumInfo
    var size: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ArtworkView(track: album.cover, animated: false, small: true, cornerRadius: 8, bordered: false)
                .aspectRatio(1, contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.bottom, 5)
            Text(album.title).font(.system(size: 13)).lineLimit(1)
            Text(album.artist.isEmpty ? "Artiste inconnu" : album.artist)
                .font(.system(size: 13)).foregroundStyle(AM.secondary).lineLimit(1)
        }
        .frame(width: size)
        .contentShape(Rectangle())
    }
}

// MARK: Bibliothèque

struct AMLibrary: View {
    @Binding var showSettings: Bool
    @Environment(Library.self) private var library
    @State private var importMode: SimpleImportMode?
    @State private var showImporter = false
    @State private var picked: [URL] = []
    @State private var showReview = false
    @State private var showWifi = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    row("Playlists", "music.note.list", .playlists)
                    row("Artistes", "music.microphone", .artists)
                    row("Albums", "square.stack", .albums)
                    row("Morceaux", "music.note", .songs)
                    row("Morceaux favoris", "star", .favorites)
                }
                .padding(.bottom, 26)
                Text("Ajoutés récemment").font(.system(size: 22, weight: .bold)).padding(.horizontal, 20).padding(.bottom, 12)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 20) {
                    ForEach(library.recentlyAdded.prefix(24)) { a in
                        NavigationLink(value: AMRoute.album(a.id)) { AMAlbumCell(album: a) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .navigationTitle("Bibliothèque")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Importer un album", systemImage: "square.stack") { importMode = .album; showImporter = true }
                    Button("Importer des morceaux", systemImage: "music.note") { importMode = .loose; showImporter = true }
                    Button("Recevoir par Wi‑Fi", systemImage: "wifi") { showWifi = true }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Ajouter de la musique")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
                    .accessibilityLabel("Réglages")
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.audio, .lrc], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty { picked = urls; showReview = true }
        }
        .sheet(isPresented: $showReview, onDismiss: { importMode = nil }) {
            SimpleImportReview(urls: picked, mode: importMode ?? .loose)
                .presentationBackground(Color(white: 0.11))
        }
        .navigationDestination(isPresented: $showWifi) { WifiTransferView() }
    }

    private func row(_ title: String, _ icon: String, _ route: AMRoute) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: icon).font(.system(size: 21)).foregroundStyle(AM.accent).frame(width: 30)
                    Text(title).font(.system(size: 21))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .frame(height: 50)
                AM.separator.frame(height: 0.5).padding(.leading, 44)
            }
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct AMAlbumsGrid: View {
    @Environment(Library.self) private var library
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 20) {
                ForEach(library.albums.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) { a in
                    NavigationLink(value: AMRoute.album(a.id)) { AMAlbumCell(album: a) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .navigationTitle("Albums")
    }
}

struct AMArtistsList: View {
    @Environment(Library.self) private var library
    var body: some View {
        List(library.artists.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { a in
            NavigationLink(value: AMRoute.artist(a.id)) {
                HStack(spacing: 14) {
                    AMArtistImage(artist: a).frame(width: 48, height: 48)
                    Text(a.name).font(.system(size: 17))
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .navigationTitle("Artistes")
    }
}

struct AMArtistImage: View {
    let artist: ArtistInfo
    @Environment(Library.self) private var library
    var body: some View {
        Group {
            if let img = library.artistImage(artist.id) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ArtworkView(track: artist.albums.first?.cover ?? artist.tracks.first, animated: false, small: true, cornerRadius: 0, bordered: false)
            }
        }
        .clipShape(Circle())
    }
}

struct AMPlaylistsList: View {
    @Environment(Library.self) private var library
    @State private var naming = false
    @State private var name = ""
    var body: some View {
        List {
            Button { naming = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "plus").font(.system(size: 22)).foregroundStyle(AM.accent)
                        .frame(width: 56, height: 56).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    Text("Nouvelle playlist…").font(.system(size: 17)).foregroundStyle(AM.accent)
                }
            }
            .listRowBackground(Color.clear)
            ForEach(library.sortedPlaylists) { p in
                NavigationLink(value: AMRoute.playlist(p.id)) {
                    HStack(spacing: 14) {
                        ArtworkView(track: library.tracks(p.trackIDs).first, animated: false, small: true, cornerRadius: 6, bordered: false)
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.system(size: 17)).lineLimit(1)
                            Text("\(p.trackIDs.count) morceaux").font(.system(size: 13)).foregroundStyle(AM.secondary)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Playlists")
        .alert("Nouvelle playlist", isPresented: $naming) {
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) { name = "" }
            Button("Créer") { if !name.isEmpty { _ = library.createPlaylist(name: name) }; name = "" }
        }
    }
}

struct AMSongsList: View {
    let title: String
    let favoritesOnly: Bool
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    var body: some View {
        let list = (favoritesOnly ? library.favorites : library.tracks)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                AMPlayButtons(play: { SimpleSource.set(title); player.play(ids: list.map(\.id), shuffled: false) },
                              shuffle: { SimpleSource.set(title); player.play(ids: list.map(\.id), shuffled: true) })
                    .padding(.horizontal, 20).padding(.vertical, 12)
                ForEach(list) { t in
                    AMSongRow(track: t, queue: list.map(\.id), source: title, showArt: true)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .navigationTitle(title)
    }
}

struct AMPlayButtons: View {
    let play: () -> Void
    let shuffle: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            button("Lire", "play.fill", play)
            button("Aléatoire", "shuffle", shuffle)
        }
    }
    private func button(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AM.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Ligne de morceau

struct AMSongRow: View {
    let track: Track
    let queue: [UUID]
    var source: String = ""
    var showArt = false
    var number: Int? = nil
    var showArtist = true
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var editing = false

    var body: some View {
        let current = player.currentID == track.id
        HStack(spacing: number != nil ? 11 : 12) {
            if let number {
                Group {
                    if current {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            .foregroundStyle(AM.accent)
                    } else {
                        Text("\(number)").foregroundStyle(.white.opacity(0.51))
                    }
                }
                .font(.system(size: 16))
                .frame(width: 21, alignment: .center)
            } else if showArt {
                ArtworkView(track: track, animated: false, small: true, cornerRadius: 5, bordered: false)
                    .frame(width: AM.rowArt, height: AM.rowArt)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                AMTitle(text: track.title, explicit: track.explicit, font: .system(size: number != nil ? 16 : 17))
                    .foregroundStyle(current && number == nil ? AM.accent : .primary)
                if showArtist {
                    Text(track.displayArtist).font(.system(size: 13)).foregroundStyle(AM.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AMTrackMenu(track: track, editing: $editing) {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .frame(minHeight: number != nil ? 54 : 56)
        .overlay(alignment: .bottom) { Color.white.opacity(0.1).frame(height: 1 / 3).padding(.leading, number != nil ? 32 : (showArt ? AM.rowArt + 12 : 0)) }
        .contentShape(Rectangle())
        .onTapGesture {
            if !source.isEmpty { SimpleSource.set(source) }
            player.play(ids: queue, startAt: track.id)
        }
        .sheet(isPresented: $editing) { SimpleEditSheet(target: .track(track.id)) }
    }
}

/// Le menu ⋯ d'un morceau, comme Apple Music.
struct AMTrackMenu<L: View>: View {
    let track: Track
    @Binding var editing: Bool
    var inPlayer = false
    @ViewBuilder var label: () -> L
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AMRouter.self) private var router

    var body: some View {
        Menu {
            ControlGroup {
                Button { player.playNext([track.id]); SimpleFeedback.shared.show("Lu ensuite") } label: {
                    Label("Lire ensuite", systemImage: "text.insert")
                }
                Button { library.toggleFavorite(track.id) } label: {
                    Label(track.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris",
                          systemImage: track.isFavorite ? "star.slash" : "star")
                }
                ShareLink(item: library.audioURL(track)) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
            Menu {
                Button("Nouvelle playlist…", systemImage: "plus") {
                    let p = library.createPlaylist(name: "Nouvelle playlist", trackIDs: [track.id])
                    SimpleFeedback.shared.show("Ajouté à « \(p.name) »")
                }
                ForEach(library.sortedPlaylists) { p in
                    Button(p.name) { library.add([track.id], toPlaylist: p.id); SimpleFeedback.shared.show("Ajouté à « \(p.name) »") }
                }
            } label: { Label("Ajouter à la playlist", systemImage: "text.badge.plus") }
            if !inPlayer {
                Button { player.playLater([track.id]); SimpleFeedback.shared.show("Lu plus tard") } label: {
                    Label("Lire plus tard", systemImage: "text.append")
                }
            }
            Divider()
            if let a = library.albums.first(where: { $0.tracks.contains { $0.id == track.id } }) {
                Button { router.open(.album(a.id)) } label: {
                    Label { Text("Voir l’album"); Text(a.title) } icon: { Image(systemName: "music.note.square") }
                }
            }
            if let ar = library.artists.first(where: { $0.tracks.contains { $0.id == track.id } }) {
                Button { router.open(.artist(ar.id)) } label: {
                    Label { Text("Voir l’artiste"); Text(ar.name) } icon: { Image(systemName: "music.microphone") }
                }
            }
            if inPlayer {
                Menu {
                    Picker("Vitesse", selection: Binding(get: { SoundEffect.speedGroup.contains(player.effect) ? player.effect : .original },
                                                         set: { player.setEffect($0) })) {
                        Text("Normale").tag(SoundEffect.original)
                        Text("Slowed").tag(SoundEffect.slowed)
                        Text("Speed up").tag(SoundEffect.spedUp)
                        Text("Nightcore").tag(SoundEffect.nightcore)
                    }
                } label: { Label("Vitesse", systemImage: "gauge.with.dots.needle.50percent") }
                Menu {
                    Button("Désactivée") { player.setSleepTimer(minutes: nil) }
                    Button("Fin du morceau") { player.setSleepAtTrackEnd() }
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.setSleepTimer(minutes: m) } }
                } label: { Label("Minuterie", systemImage: "moon.zzz") }
            }
            Divider()
            Button { editing = true } label: { Label("Modifier", systemImage: "pencil") }
            if !inPlayer {
                Button(role: .destructive) { SimpleFeedback.shared.remove([track.id], label: track.title, library: library) } label: {
                    Label("Supprimer de la bibliothèque", systemImage: "trash")
                }
            }
        } label: { label() }
        .accessibilityLabel("Plus d’options")
    }
}

// MARK: Page album

struct AMAlbumPage: View {
    let albumID: String
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AppSettings.self) private var settings
    @State private var editing = false
    @State private var scrolled: CGFloat = 0

    var body: some View {
        if let a = library.album(albumID) {
            let moving = settings.animatedArtwork && library.motion(a.cover) != nil
            let ids = a.tracks.map(\.id)
            ScrollView {
                VStack(spacing: 0) {
                    if moving {
                        motionHeader(a)
                    } else {
                        staticHeader(a)
                    }
                    buttons(a, ids: ids).padding(.top, 15.5)
                    VStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                            AMSongRow(track: t, queue: ids, source: a.title,
                                      number: t.trackNumber > 0 ? t.trackNumber : i + 1, showArtist: t.artist != a.artist)
                        }
                    }
                    .overlay(alignment: .top) { Color.white.opacity(0.1).frame(height: 1 / 3) }
                    .padding(.horizontal, 20)
                    .padding(.top, 34)
                    footer(a).padding(.horizontal, 20).padding(.top, 16)
                }
                .padding(.bottom, 40)
            }
            .amScrollOffset { scrolled = $0 }
            .ignoresSafeArea(edges: moving ? .top : [])
            .background { AM.albumBackground.ignoresSafeArea() }
            .navigationTitle(scrolled > (moving ? 380 : 330) ? a.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: library.audioURL(a.cover)) { Image(systemName: "square.and.arrow.up").foregroundStyle(.white) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Lire ensuite", systemImage: "text.insert") { player.playNext(ids) }
                        Button("Lire plus tard", systemImage: "text.append") { player.playLater(ids) }
                        Divider()
                        Button("Modifier l’album", systemImage: "pencil") { editing = true }
                    } label: { Image(systemName: "ellipsis").foregroundStyle(.white) }
                }
            }
            .sheet(isPresented: $editing) {
                SimpleEditSheet(target: .album(albumID), onAlbumRenamed: { _ in })
            }
        } else {
            SimpleEmpty(icon: "square.stack", title: "Album introuvable", text: "Il a peut-être été renommé ou supprimé.")
        }
    }

    /// Pochette animée (mesures Apple Music) : 440 pt de haut depuis le haut de l'écran, nette jusqu'à 75 %,
    /// puis floutée et fondue dans le fond (19/255). Titre 22 pt gras (ligne de base 412), artiste 22 pt,
    /// genre · année 11,5 pt à 64 %, boutons de 48 pt centrés à 502.
    private func motionHeader(_ a: AlbumInfo) -> some View {
        let w = UIScreen.main.bounds.width
        let h: CGFloat = 440 + (AMScreen.safeTop - 47)
        return ZStack(alignment: .top) {
            AM.albumBackground
            // Tirée vers le bas, la pochette grandit depuis le haut au lieu de laisser un vide.
            let pull = max(0, -scrolled)
            AMProjectedArt(track: a.cover, animated: true, size: w * 1.103, top: 65 + (AMScreen.safeTop - 47), width: w, below: 60,
                           fadeStart: 335 + (AMScreen.safeTop - 47), fadeEnd: 445 + (AMScreen.safeTop - 47))
                .scaleEffect((h + pull) / h, anchor: .bottom)
            titleStack(a, artistColor: .white)
                .padding(.top, h - 440 + 412.3 - 22 * 0.952)
        }
        // La pochette déborde sous les boutons, mais la page continue à 440 pt (+ le titre).
        .frame(width: w, height: h + 22.7, alignment: .top)
    }

    private func staticHeader(_ a: AlbumInfo) -> some View {
        VStack(spacing: 0) {
            ArtworkView(track: a.cover, animated: false, cornerRadius: 10, bordered: false)
                .frame(width: 270, height: 270)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .padding(.top, 10)
                .padding(.bottom, 18)
            titleStack(a, artistColor: AM.accent)
        }
    }

    private func titleStack(_ a: AlbumInfo, artistColor: Color) -> some View {
        let parts = [AlbumGenres.genre(a.id), a.year > 0 ? String(a.year) : nil].compactMap { $0 }
        return VStack(spacing: 0) {
            Text(a.title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.center).lineLimit(2)
            Text(a.artist.isEmpty ? "Artiste inconnu" : a.artist).font(.system(size: 22)).foregroundStyle(artistColor)
                .padding(.top, 2.2)
            Text(parts.isEmpty ? " " : parts.joined(separator: " · "))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.64))
                .padding(.top, 3)
        }
        .padding(.horizontal, 30)
    }

    /// Aléatoire (rond 48), Lire (capsule blanche 160 × 48), + (rond 48), écarts de 14.
    private func buttons(_ a: AlbumInfo, ids: [UUID]) -> some View {
        HStack(spacing: 14) {
            circle("shuffle", "Aléatoire") { SimpleSource.set(a.title); player.play(ids: ids, shuffled: true) }
            Button { SimpleSource.set(a.title); player.play(ids: ids, shuffled: false) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.system(size: 16))
                    Text("Lire").font(.system(size: 18, weight: .semibold))
                }
                .foregroundStyle(.black)
                .frame(width: 160, height: 48)
                .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            circle("plus", "Lire plus tard") { player.playLater(ids); SimpleFeedback.shared.show("Lu plus tard") }
        }
    }

    private func circle(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.055), in: Circle())
                .platineGlass(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func footer(_ a: AlbumInfo) -> some View {
        let minutes = Int(a.duration / 60)
        let date = a.latestAdd.formatted(date: .long, time: .omitted)
        return VStack(alignment: .leading, spacing: 2) {
            Text(date)
            Text("\(a.tracks.count) morceau\(a.tracks.count > 1 ? "x" : ""), \(minutes) minute\(minutes > 1 ? "s" : "")")
        }
        .font(.system(size: 13))
        .foregroundStyle(AM.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Le bas d'une pochette qui se floute peu à peu et se fond dans le fond (Apple Music).
struct AMBottomBlur: View {
    var start: Double = 0.6
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .clear, location: start), .init(color: .black, location: min(1, start + 0.3))],
                                     startPoint: .top, endPoint: .bottom))
            LinearGradient(stops: [.init(color: .clear, location: start - 0.05), .init(color: .black.opacity(0.35), location: min(1, start + 0.22)),
                                   .init(color: .black.opacity(0.55), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }
}

// MARK: Artiste et playlist

struct AMArtistPage: View {
    let artistID: String
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        if let ar = library.artist(artistID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 10) {
                        AMArtistImage(artist: ar).frame(width: 180, height: 180)
                        Text(ar.name).font(.system(size: 28, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    AMPlayButtons(play: { SimpleSource.set(ar.name); player.play(ids: ar.tracks.map(\.id), shuffled: false) },
                                  shuffle: { SimpleSource.set(ar.name); player.play(ids: ar.tracks.map(\.id), shuffled: true) })
                        .padding(.horizontal, 20)
                    Text("Albums").font(.system(size: 22, weight: .bold)).padding(.horizontal, 20)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(ar.albums) { a in
                                NavigationLink(value: AMRoute.album(a.id)) { AMAlbumCell(album: a, size: 170) }.buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                    Text("Morceaux").font(.system(size: 22, weight: .bold)).padding(.horizontal, 20)
                    LazyVStack(spacing: 0) {
                        ForEach(ar.tracks.sorted { $0.playCount > $1.playCount }) { t in
                            AMSongRow(track: t, queue: ar.tracks.map(\.id), source: ar.name, showArt: true, showArtist: false)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 30)
            }
            .navigationBarTitleDisplayMode(.inline)
        } else {
            SimpleEmpty(icon: "music.microphone", title: "Artiste introuvable", text: "")
        }
    }
}

struct AMPlaylistPage: View {
    let playlistID: UUID
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        if let p = library.playlist(playlistID) {
            let tracks = library.tracks(p.trackIDs)
            ScrollView {
                VStack(spacing: 14) {
                    ArtworkView(track: tracks.first, animated: false, cornerRadius: 10, bordered: false)
                        .frame(width: 240, height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(p.name).font(.system(size: 20, weight: .bold))
                    AMPlayButtons(play: { SimpleSource.set(p.name); player.play(ids: p.trackIDs, shuffled: false) },
                                  shuffle: { SimpleSource.set(p.name); player.play(ids: p.trackIDs, shuffled: true) })
                        .padding(.horizontal, 20)
                    LazyVStack(spacing: 0) {
                        ForEach(tracks) { t in AMSongRow(track: t, queue: p.trackIDs, source: p.name, showArt: true) }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 30)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Supprimer la playlist", systemImage: "trash", role: .destructive) { library.deletePlaylist(p.id) }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        } else {
            SimpleEmpty(icon: "music.note.list", title: "Playlist introuvable", text: "")
        }
    }
}

// MARK: Recherche

struct AMSearch: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var query = ""
    @AppStorage("amRecentSearches") private var recentRaw = ""

    private var recents: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if q.isEmpty {
                    if !recents.isEmpty {
                        HStack {
                            Text("Recherches récentes").font(.system(size: 20, weight: .bold))
                            Spacer()
                            Button("Effacer") { recentRaw = "" }.font(.system(size: 17)).foregroundStyle(AM.red)
                        }
                        .padding(.bottom, 10)
                        AM.separator.frame(height: 0.5)
                        ForEach(recents, id: \.self) { r in recentRow(r) }
                    } else {
                        Text("Cherche dans ta bibliothèque : artistes, albums, morceaux, paroles.")
                            .font(.system(size: 15)).foregroundStyle(AM.secondary).padding(.top, 40)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    results(q)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Recherche")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artistes, morceaux, paroles…")
        .onSubmit(of: .search) { remember(q) }
    }

    private func remember(_ q: String) {
        guard !q.isEmpty else { return }
        recentRaw = ([q] + recents.filter { $0.caseInsensitiveCompare(q) != .orderedSame }).prefix(12).joined(separator: "\n")
    }

    @ViewBuilder private func recentRow(_ r: String) -> some View {
        if let ar = library.artists.first(where: { $0.name.caseInsensitiveCompare(r) == .orderedSame }) {
            NavigationLink(value: AMRoute.artist(ar.id)) { resultRow(AnyView(AMArtistImage(artist: ar)), circle: true, ar.name, "Artiste") }
                .buttonStyle(.plain)
        } else if let a = library.albums.first(where: { $0.title.caseInsensitiveCompare(r) == .orderedSame }) {
            NavigationLink(value: AMRoute.album(a.id)) {
                resultRow(AnyView(ArtworkView(track: a.cover, animated: false, small: true, cornerRadius: 0, bordered: false)), circle: false,
                          a.title, "Album · \(a.artist)", explicit: a.tracks.contains(where: \.explicit))
            }
            .buttonStyle(.plain)
        } else {
            Button { query = r } label: { resultRow(AnyView(Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(AM.secondary)), circle: true, r, "Recherche") }
                .buttonStyle(.plain)
        }
    }

    private func resultRow(_ image: AnyView, circle: Bool, _ title: String, _ subtitle: String, explicit: Bool = false) -> some View {
        HStack(spacing: 14) {
            image.frame(width: 56, height: 56)
                .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 5, style: .continuous)))
            VStack(alignment: .leading, spacing: 2) {
                AMTitle(text: title, explicit: explicit)
                Text(subtitle).font(.system(size: 14)).foregroundStyle(AM.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { AM.separator.frame(height: 0.5).padding(.leading, 70) }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func results(_ q: String) -> some View {
        let artists = library.artists.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(4)
        let albums = library.albums.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) }.prefix(8)
        let songs = library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
                || ($0.lyrics.map { LyricsParser.plainText($0).localizedCaseInsensitiveContains(q) } ?? false)
        }.prefix(30)
        ForEach(Array(artists)) { ar in
            NavigationLink(value: AMRoute.artist(ar.id)) { resultRow(AnyView(AMArtistImage(artist: ar)), circle: true, ar.name, "Artiste") }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { remember(ar.name) })
        }
        ForEach(Array(albums)) { a in
            NavigationLink(value: AMRoute.album(a.id)) {
                resultRow(AnyView(ArtworkView(track: a.cover, animated: false, small: true, cornerRadius: 0, bordered: false)), circle: false,
                          a.title, "Album · \(a.artist)", explicit: a.tracks.contains(where: \.explicit))
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { remember(a.title) })
        }
        ForEach(Array(songs)) { t in
            AMSongRow(track: t, queue: songs.map(\.id), source: "Recherche", showArt: true)
                .simultaneousGesture(TapGesture().onEnded { remember(q) })
        }
        if artists.isEmpty && albums.isEmpty && songs.isEmpty {
            Text("Aucun résultat pour « \(q) »").font(.system(size: 15)).foregroundStyle(AM.secondary)
                .frame(maxWidth: .infinity).padding(.top, 40)
        }
    }
}

// MARK: Réglages

struct AMSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @AppStorage("simpleChorusHaptic") private var chorusHaptic = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Pochettes animées", isOn: Bindable(settings).animatedArtwork)
                    Toggle("Vibrer au refrain", isOn: $chorusHaptic)
                }
                Section {
                    NavigationLink("Recevoir par Wi‑Fi") { WifiTransferView() }
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .tint(AM.red)
        .preferredColorScheme(.dark)
    }
}

// MARK: Fond flou du lecteur (couleurs de la pochette)

struct AMArtBackground: View {
    let track: Track?
    var dim: Double = 0
    @Environment(Library.self) private var library

    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(red: 31 / 255, green: 34 / 255, blue: 37 / 255)
                    if let track, let img = library.thumbnail(for: track) ?? library.image(for: track) {
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: side * 1.3, height: side * 1.3)
                            .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 120) * 3))
                            .offset(x: sin(t / 9) * side * 0.08, y: cos(t / 11) * side * 0.06)
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: side * 0.9, height: side * 0.9)
                            .rotationEffect(.degrees(-t.truncatingRemainder(dividingBy: 90) * 4))
                            .offset(x: cos(t / 7) * side * 0.12, y: sin(t / 8) * side * 0.14)
                            .opacity(0.7)
                    }
                }
                .opacity(1)
                .overlay {
                    Color(red: 31 / 255, green: 34 / 255, blue: 37 / 255).opacity(0.75)
                }
                .frame(width: g.size.width, height: g.size.height)
                .blur(radius: 80)
                .saturation(0.9)
                .overlay(Color.black.opacity(dim))
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Position de défilement (iOS 18) ; sans effet sur iOS 17.
    @ViewBuilder func amScrollOffset(_ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, v in action(v) }
        } else {
            self
        }
    }
}
