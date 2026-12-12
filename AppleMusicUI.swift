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
            if explicit { AMExplicit(size: badge) }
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
            .tint(AM.red)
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
        HStack(spacing: 10) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: 6, bordered: false)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .zoomSource("amNowPlaying", in: zoom)
            VStack(alignment: .leading, spacing: 0) {
                Text(t?.title ?? "Pas de lecture en cours").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let t { Text(t.displayArtist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { taps += 1; player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
                    .frame(width: 34, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(t == nil)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            Button { taps += 1; player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 17)).frame(width: 32, height: 36)
            }
            .disabled(t == nil)
            .accessibilityLabel("Suivant")
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 10)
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
                    albumShelf("Ajoutés récemment", Array(library.recentlyAdded.prefix(12)))
                    if !library.favorites.isEmpty { songsShelf("Tes favoris", Array(library.favorites.prefix(12))) }
                    songsShelf("À réécouter", Array(library.recentlyPlayed.prefix(12)))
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
                    Image(systemName: icon).font(.system(size: 21)).foregroundStyle(AM.red).frame(width: 30)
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
                    Image(systemName: "plus").font(.system(size: 22)).foregroundStyle(AM.red)
                        .frame(width: 56, height: 56).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    Text("Nouvelle playlist…").font(.system(size: 17)).foregroundStyle(AM.red)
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
                .foregroundStyle(AM.red)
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
        HStack(spacing: 12) {
            if let number {
                Group {
                    if current {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            .foregroundStyle(AM.red)
                    } else {
                        Text("\(number)").foregroundStyle(AM.secondary)
                    }
                }
                .font(.system(size: 15))
                .frame(width: 22, alignment: .center)
            } else if showArt {
                ArtworkView(track: track, animated: false, small: true, cornerRadius: 5, bordered: false)
                    .frame(width: AM.rowArt, height: AM.rowArt)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                AMTitle(text: track.title, explicit: track.explicit)
                    .foregroundStyle(current && number == nil ? AM.red : .primary)
                if showArtist {
                    Text(track.displayArtist).font(.system(size: 13)).foregroundStyle(AM.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AMTrackMenu(track: track, editing: $editing) {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { AM.separator.frame(height: 0.5).padding(.leading, number != nil ? 34 : (showArt ? AM.rowArt + 12 : 0)) }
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
                    buttons(a, ids: ids).padding(.top, 14)
                    VStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                            AMSongRow(track: t, queue: ids, source: a.title,
                                      number: t.trackNumber > 0 ? t.trackNumber : i + 1, showArtist: t.artist != a.artist)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 22)
                    footer(a).padding(.horizontal, 20).padding(.top, 16)
                }
                .padding(.bottom, 40)
            }
            .amScrollOffset { scrolled = $0 }
            .ignoresSafeArea(edges: moving ? .top : [])
            .background { if moving { AMArtBackground(track: a.cover, dim: 0.55).ignoresSafeArea() } }
            .navigationTitle(scrolled > (moving ? 380 : 330) ? a.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: library.audioURL(a.cover)) { Image(systemName: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Lire ensuite", systemImage: "text.insert") { player.playNext(ids) }
                        Button("Lire plus tard", systemImage: "text.append") { player.playLater(ids) }
                        Divider()
                        Button("Modifier l’album", systemImage: "pencil") { editing = true }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
            .sheet(isPresented: $editing) {
                SimpleEditSheet(target: .album(albumID), onAlbumRenamed: { _ in })
            }
        } else {
            SimpleEmpty(icon: "square.stack", title: "Album introuvable", text: "Il a peut-être été renommé ou supprimé.")
        }
    }

    /// Pochette animée : toute la largeur, jusqu'en haut, floutée et fondue en bas (comme Apple Music).
    private func motionHeader(_ a: AlbumInfo) -> some View {
        let w = UIScreen.main.bounds.width
        let h = w * 1.16
        return ZStack(alignment: .bottom) {
            ArtworkView(track: a.cover, animated: true, cornerRadius: 0, bordered: false)
                .frame(width: h, height: h)
                .frame(width: w, height: h)
                .clipped()
                .overlay { AMBottomBlur(start: 0.62) }
            VStack(spacing: 2) {
                Text(a.title).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center)
                Text(a.artist.isEmpty ? "Artiste inconnu" : a.artist).font(.system(size: 20))
                metaLine(a).padding(.top, 2)
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 4)
        }
        .frame(width: w, height: h)
    }

    private func staticHeader(_ a: AlbumInfo) -> some View {
        VStack(spacing: 2) {
            ArtworkView(track: a.cover, animated: false, cornerRadius: 10, bordered: false)
                .frame(width: 266, height: 266)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .padding(.top, 8)
                .padding(.bottom, 16)
            Text(a.title).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center)
            Text(a.artist.isEmpty ? "Artiste inconnu" : a.artist).font(.system(size: 20)).foregroundStyle(AM.red)
            metaLine(a).padding(.top, 2)
        }
        .padding(.horizontal, 30)
    }

    private func metaLine(_ a: AlbumInfo) -> some View {
        let parts = [AlbumGenres.genre(a.id), a.year > 0 ? String(a.year) : nil].compactMap { $0 }
        return Text(parts.joined(separator: " · "))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.6))
    }

    private func buttons(_ a: AlbumInfo, ids: [UUID]) -> some View {
        HStack(spacing: 22) {
            circle("shuffle", "Aléatoire") { SimpleSource.set(a.title); player.play(ids: ids, shuffled: true) }
            Button { SimpleSource.set(a.title); player.play(ids: ids, shuffled: false) } label: {
                Label("Lire", systemImage: "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 116, height: 44)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            circle("plus", "Lire plus tard") { player.playLater(ids); SimpleFeedback.shared.show("Lu plus tard") }
        }
    }

    private func circle(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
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
    var dim: Double = 0.35
    @Environment(Library.self) private var library

    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(white: 0.12)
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

// MARK: Lecteur plein écran

struct AMPlayer: View {
    enum Mode { case art, lyrics, queue }
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .art
    @State private var volume = VolumeModel()
    @State private var editing = false
    @State private var pull: CGFloat = 0
    @Namespace private var ns

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        let moving = t.flatMap { settings.animatedArtwork ? library.motion($0) : nil } != nil
        let fullBleed = moving && mode == .art
        VStack(spacing: 0) {
            // Poignée
            Capsule().fill(.white.opacity(0.35)).frame(width: 60, height: 5)
                .frame(maxWidth: .infinity).frame(height: 30)
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
            switch mode {
            case .art:
                if fullBleed {
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    bigArt(t)
                    Spacer(minLength: 0)
                }
                titleRow(t).padding(.top, fullBleed ? 0 : 6)
            case .lyrics:
                compactHeader(t).padding(.top, 14)
                if let t {
                    ZStack(alignment: .bottomTrailing) {
                        SimpleLyrics(track: t)
                        AMSingButton().padding(.trailing, 32).padding(.bottom, 8)
                    }
                    .transition(.opacity)
                } else { Spacer() }
            case .queue:
                compactHeader(t).padding(.top, 14)
                AMQueue().transition(.opacity)
            }
            AMScrubber().padding(.horizontal, 32).padding(.top, mode == .art ? 26 : 8)
            controls.padding(.top, 16)
            AMVolume(model: volume).padding(.horizontal, 32).padding(.top, 24)
            bottomRow.padding(.top, 22)
            AMRouteName().padding(.top, 2).padding(.bottom, 4)
        }
        .foregroundStyle(.white)
        .background(alignment: .topLeading) {
            HiddenVolumeView(model: volume)
                .frame(width: 1, height: 1).clipped().opacity(0.001).offset(x: -50, y: -50)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                AMArtBackground(track: t)
                if moving {
                    // Comme Apple Music : la pochette animée remplit le haut de l'écran, le bas se floute et se fond.
                    let w = UIScreen.main.bounds.width
                    let h: CGFloat = 520
                    ArtworkView(track: t, animated: true, cornerRadius: 0, bordered: false)
                        .frame(width: h, height: h)
                        .frame(width: w, height: h)
                        .clipped()
                        .overlay { AMBottomBlur(start: 0.66) }
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .opacity(fullBleed ? 1 : 0)
                        .animation(.easeInOut(duration: 0.4), value: fullBleed)
                        .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea()
        }
        .offset(y: pull)
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { v in
                    if v.translation.height > 0, abs(v.translation.height) > abs(v.translation.width), v.startLocation.y < 200 { pull = v.translation.height }
                }
                .onEnded { v in
                    if pull > 130 || (v.predictedEndTranslation.height > 400 && pull > 40) { dismiss() }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { pull = 0 }
                }
        )
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $editing) { if let t { SimpleEditSheet(target: .track(t.id)) } }
        .onChange(of: player.currentID) { _, id in if id == nil { dismiss() } }
    }

    /// Pochette fixe : grande, arrondie, elle rapetisse quand on met en pause.
    private func bigArt(_ t: Track?) -> some View {
        ArtworkView(track: t, animated: false, cornerRadius: 10, bordered: false)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .matchedGeometryEffect(id: "art", in: ns)
            .shadow(color: .black.opacity(player.isPlaying ? 0.45 : 0.25), radius: player.isPlaying ? 30 : 14, y: player.isPlaying ? 18 : 8)
            .scaleEffect(player.isPlaying ? 1 : 0.78)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
            .padding(.horizontal, 32)
    }

    private func titleRow(_ t: Track?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                AMTitle(text: t?.title ?? "", explicit: t?.explicit ?? false, font: .system(size: 22, weight: .bold), badge: 15)
                Text(t?.displayArtist ?? "").font(.system(size: 22)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(t?.id)
            .transition(.opacity)
            moreButton(t)
        }
        .padding(.horizontal, 32)
        .animation(.easeInOut(duration: 0.25), value: t?.id)
    }

    private func compactHeader(_ t: Track?) -> some View {
        HStack(spacing: 14) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: 8, bordered: false)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .matchedGeometryEffect(id: "art", in: ns)
                .onTapGesture { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { mode = .art } }
            VStack(alignment: .leading, spacing: 1) {
                AMTitle(text: t?.title ?? "", explicit: t?.explicit ?? false, font: .system(size: 17, weight: .semibold), badge: 13)
                Text(t?.displayArtist ?? "").font(.system(size: 17)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            moreButton(t)
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder private func moreButton(_ t: Track?) -> some View {
        if let t {
            AMTrackMenu(track: t, editing: $editing, inPlayer: true) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .bold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            AMTransport(icon: "backward.fill", size: 34, label: "Précédent") { player.previous() }.frame(maxWidth: .infinity)
            AMTransport(icon: player.isPlaying ? "pause.fill" : "play.fill", size: 44,
                        label: player.isPlaying ? "Pause" : "Lecture") { player.togglePlay() }.frame(maxWidth: .infinity)
            AMTransport(icon: "forward.fill", size: 34, label: "Suivant") { player.next() }.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 32)
        .frame(height: 64)
    }

    private var bottomRow: some View {
        HStack(spacing: 0) {
            toggle("quote.bubble", on: mode == .lyrics, label: "Paroles") { switchTo(.lyrics) }.frame(maxWidth: .infinity)
            RoutePicker(tint: UIColor(white: 1, alpha: 0.6)).frame(width: 30, height: 30).frame(width: 44, height: 44)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("AirPlay")
            toggle("list.bullet", on: mode == .queue, label: "À suivre") { switchTo(.queue) }
                .overlay(alignment: .topTrailing) {
                    if player.shuffle && mode != .queue {
                        Image(systemName: "shuffle").font(.system(size: 9, weight: .bold))
                            .frame(width: 18, height: 18)
                            .background(Color(white: 0.22), in: Circle())
                            .offset(x: 6, y: -2)
                    }
                }
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 32)
        .buttonStyle(.plain)
    }

    private func switchTo(_ m: Mode) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { mode = mode == m ? .art : m }
    }

    private func toggle(_ icon: String, on: Bool, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(on ? Color.black.opacity(0.6) : Color.white.opacity(0.6))
                .frame(width: 38, height: 38)
                .background(on ? Color.white.opacity(0.55) : .clear, in: Circle())
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Le nom de la sortie audio sous les boutons (« AirPods de … »).
struct AMRouteName: View {
    @State private var name = AMRouteName.current()
    var body: some View {
        Text(name ?? " ")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .frame(height: 18)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
                name = AMRouteName.current()
            }
    }
    static func current() -> String? {
        guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first, out.portType != .builtInSpeaker else { return nil }
        return out.portName
    }
}

/// Bouton du lecteur : grand symbole, un rond apparaît sous le doigt.
struct AMTransport: View {
    let icon: String
    let size: CGFloat
    let label: String
    let action: () -> Void
    @State private var pressed = false
    @State private var taps = 0

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 80, height: 64)
            .background(Circle().fill(.white.opacity(pressed ? 0.14 : 0)).frame(width: 72, height: 72))
            .scaleEffect(pressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: pressed)
            .contentShape(Circle())
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 40, pressing: { pressed = $0 }) {}
            .simultaneousGesture(TapGesture().onEnded { taps += 1; action() })
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// La barre d'Apple Music : 7 pt, sans rond, elle grossit quand on la tient.
struct AMBar: View {
    var value: Double
    var height: CGFloat = 7
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void = { _ in }
    @State private var start: Double?
    @State private var live: Double?

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let v = min(1, max(0, live ?? value))
            let active = live != nil
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Rectangle().fill(.white.opacity(active ? 0.95 : 0.6)).frame(width: w * v)
            }
            .frame(height: active ? height * 1.75 : height)
            .clipShape(Capsule())
            .scaleEffect(x: active ? 1.04 : 1, y: 1)
            .frame(maxHeight: .infinity)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: active)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    if start == nil { start = v }
                    let n = min(1, max(0, (start ?? v) + Double(d.translation.width / w)))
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

struct AMScrubber: View {
    @Environment(Player.self) private var player
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || dragValue != nil)) { _ in
            let dur = max(player.duration, 1)
            let value = dragValue ?? min(player.liveTime, dur)
            VStack(spacing: 4) {
                AMBar(value: value / dur,
                      onChange: { dragValue = $0 * dur },
                      onEnd: { player.seek(to: $0 * dur); dragValue = nil })
                    .frame(height: 20)
                ZStack {
                    HStack {
                        Text(formatTime(value))
                        Spacer()
                        Text("−" + formatTime(max(0, dur - value)))
                    }
                    if let center {
                        Text(center).font(.system(size: 12, weight: .semibold))
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(dragValue == nil ? 0.4 : 0.8))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Position")
    }

    private var center: String? {
        if player.singOn { return "Sing" }
        if player.effect != .original { return player.effect.title }
        return nil
    }
}

struct AMVolume: View {
    let model: VolumeModel
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            AMBar(value: Double(model.volume), height: 6,
                  onChange: { v in model.holding = true; model.set(Float(v)) },
                  onEnd: { _ in model.release() })
                .frame(height: 24)
                .animation(model.holding ? nil : .easeOut(duration: 0.25), value: model.volume)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.5))
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(model.volume * 100)) %")
    }
}

/// Le bouton « Sing » à droite des paroles : touche pour baisser la voix, glisse pour régler.
struct AMSingButton: View {
    @Environment(Player.self) private var player
    @State private var start: Double?

    var body: some View {
        let level = player.singOn ? 1 - player.voiceLevel : 0
        ZStack(alignment: .bottom) {
            Capsule().fill(Color.white.opacity(0.16))
            Rectangle().fill(Color.white.opacity(0.4)).frame(height: 78 * level)
            Image(systemName: "music.mic").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(player.singOn ? Color.black.opacity(0.7) : Color.white.opacity(0.85))
                .padding(.bottom, 12)
        }
        .frame(width: 38, height: 78)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onTapGesture { player.setSing(!player.singOn) }
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { v in
                if !player.singOn { player.setSing(true) }
                if start == nil { start = player.voiceLevel }
                player.setVoiceLevel((start ?? 0.12) + Double(v.translation.height / 78))
            }
            .onEnded { _ in start = nil })
        .sensoryFeedback(.selection, trigger: player.singOn)
        .accessibilityLabel("Sing")
        .accessibilityAddTraits(player.singOn ? .isSelected : [])
    }
}

/// « À suivre » comme Apple Music : 4 boutons, puis « Poursuivre la lecture ».
struct AMQueue: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage(SimpleSource.key) private var source = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                pill("shuffle", on: player.shuffle, label: "Aléatoire") { player.setShuffle(!player.shuffle) }
                pill(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, label: "Répéter") { player.cycleRepeat() }
                pill("music.mic", on: player.singOn, label: "Sing") { player.setSing(!player.singOn) }
                Menu {
                    Button("Désactivée") { player.setSleepTimer(minutes: nil) }
                    Button("Fin du morceau") { player.setSleepAtTrackEnd() }
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.setSleepTimer(minutes: m) } }
                } label: { pillLabel("moon.zzz", on: player.sleepActive) }
                .accessibilityLabel("Minuterie")
            }
            .padding(.horizontal, 32)
            .padding(.top, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !player.upNext.isEmpty {
                        sectionTitle("À suivre", nil, clear: true)
                        ForEach(player.upNext, id: \.self) { row($0, upNext: true) }
                    }
                    sectionTitle("Poursuivre la lecture", source.isEmpty ? nil : "De \(source)", clear: false)
                    ForEach(player.upcomingInQueue.map { player.queue[$0] }, id: \.self) { row($0, upNext: false) }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    private func sectionTitle(_ title: String, _ subtitle: String?, clear: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold))
                if let subtitle { Text(subtitle).font(.system(size: 15)).foregroundStyle(.white.opacity(0.5)) }
            }
            Spacer()
            if clear { Button("Effacer") { player.clearUpNext() }.font(.system(size: 15)).foregroundStyle(.white.opacity(0.6)) }
        }
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    private func pillLabel(_ icon: String, on: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(on ? Color.black.opacity(0.65) : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 37)
            .background(on ? Color.white.opacity(0.55) : Color.white.opacity(0.12), in: Capsule())
    }

    private func pill(_ icon: String, on: Bool, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(icon, on: on) }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: on)
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func row(_ id: UUID, upNext: Bool) -> some View {
        if let n = library.track(id) {
            HStack(spacing: 14) {
                ArtworkView(track: n, animated: false, small: true, cornerRadius: 6, bordered: false)
                    .frame(width: AM.rowArt, height: AM.rowArt)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    AMTitle(text: n.title, explicit: n.explicit)
                    Text(n.displayArtist).font(.system(size: 15)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer()
                Image(systemName: "line.3.horizontal").font(.system(size: 17)).foregroundStyle(.white.opacity(0.35))
            }
            .frame(height: 56)
            .contentShape(Rectangle())
            .onTapGesture {
                if upNext, let i = player.upNext.firstIndex(of: id) { player.playUpNext(at: i) }
                else if let i = player.queue.firstIndex(of: id) { player.jump(toQueueIndex: i) }
            }
            .contextMenu {
                if upNext, let i = player.upNext.firstIndex(of: id) {
                    Button("Retirer", systemImage: "minus.circle", role: .destructive) { player.removeUpNext(at: IndexSet(integer: i)) }
                }
            }
        }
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
