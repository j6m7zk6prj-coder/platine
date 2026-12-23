import Foundation
import AVFoundation
import ImageIO
import CoreImage
import UIKit
import SwiftUI
import Observation

/// Bibliothèque musicale : fichiers copiés dans l'app, métadonnées, pochettes, playlists.
@MainActor
@Observable
final class Library {
    private(set) var tracks: [Track] = [] { didSet { tracksRevision &+= 1 } }
    /// Change à chaque modification des morceaux (pour ne recalculer les albums qu'à ce moment-là).
    @ObservationIgnored private var tracksRevision = 0
    @ObservationIgnored private var albumsCache: (key: String, value: [AlbumInfo])?
    private(set) var playlists: [Playlist] = []
    /// Photo choisie pour un artiste : identifiant de l'artiste → nom du fichier image.
    private(set) var artistImages: [String: String] = [:]
    /// Format choisi pour chaque album dans la Collection : identifiant de l'album → « cd » ou « cassette ».
    private(set) var albumFormats: [String: String] = [:]
    /// Stickers holographiques posés sur chaque album : identifiant de l'album → stickers.
    private(set) var albumStickers: [String: [String]] = [:]
    /// Stickers faits à partir de tes images.
    private(set) var customStickers: [CustomSticker] = []
    /// Où chaque sticker est collé : album → sticker → position.
    private(set) var stickerPlacements: [String: [String: StickerPlacement]] = [:]
    /// Tes images pour le dos, la tranche et le disque : « genre|clé » → fichier.
    private(set) var extraImages: [String: String] = [:]
    /// Pochette officielle de chaque album : nom du fichier et type (image, GIF, vidéo).
    private(set) var albumCovers: [String: AlbumCoverFile] = [:]
    /// Ajoute aussi les stickers gagnés automatiquement (or, platine, favori, nouveau).
    var autoStickers: Bool = UserDefaults.standard.bool(forKey: "autoStickers") {
        didSet { UserDefaults.standard.set(autoStickers, forKey: "autoStickers") }
    }
    var isImporting = false
    var message: String?
    /// Change à chaque modification de pochette (sert à rafraîchir l'écran verrouillé).
    private(set) var artworkRevision = 0

    @ObservationIgnored private var positions: [UUID: Int] = [:]
    @ObservationIgnored private let images = NSCache<NSString, UIImage>()
    @ObservationIgnored private var palettes: [String: [Color]] = [:]

    // Stockage interne, invisible dans l'app Fichiers.
    static let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Platine", isDirectory: true)
    static let musicDir = base.appendingPathComponent("Music", isDirectory: true)
    static let artDir = base.appendingPathComponent("Artwork", isDirectory: true)
    static let indexURL = base.appendingPathComponent("library.json")
    static let playlistsURL = base.appendingPathComponent("playlists.json")
    static let artistsURL = base.appendingPathComponent("artists.json")
    static let formatsURL = base.appendingPathComponent("formats.json")
    static let stickersURL = base.appendingPathComponent("stickers.json")
    static let gamesURL = base.appendingPathComponent("games.json")
    static let customStickersURL = base.appendingPathComponent("customstickers.json")
    static let placementsURL = base.appendingPathComponent("placements.json")
    static let extraImagesURL = base.appendingPathComponent("extraimages.json")
    static let albumCoversURL = base.appendingPathComponent("albumcovers.json")
    static let platformsURL = base.appendingPathComponent("platforms.json")
    /// Dossier visible dans Fichiers et dans iTunes sur PC : tout ce qu'on y dépose est importé.
    static let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac", "m4b"]

    init() {
        for dir in [Self.musicDir, Self.artDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        load()
    }

    // MARK: Accès

    func track(_ id: UUID) -> Track? {
        guard let i = positions[id], i < tracks.count, tracks[i].id == id else {
            return tracks.first { $0.id == id }
        }
        return tracks[i]
    }

    func tracks(_ ids: [UUID]) -> [Track] { ids.compactMap { track($0) } }

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    func audioURL(_ t: Track) -> URL { Self.musicDir.appendingPathComponent(t.audioFile) }

    /// La pochette normale (image) : celle que tu as choisie, sinon celle du fichier audio.
    func stillURL(_ t: Track) -> URL? {
        if let c = t.customArtwork, (t.customKind ?? .image) == .image { return Self.artDir.appendingPathComponent(c) }
        if let e = t.embeddedArtwork { return Self.artDir.appendingPathComponent(e) }
        // Sinon, la vraie pochette de l'album — même si le morceau a une pochette animée :
        // l'animation s'ajoute à la pochette, elle ne la remplace pas.
        if let c = albumCovers[t.albumKey], c.kind == .image { return Self.artDir.appendingPathComponent(c.file) }
        // Pas de pochette d'album choisie : celle d'un autre son du même album.
        if !t.album.isEmpty, let name = siblingStill(t) { return Self.artDir.appendingPathComponent(name) }
        return nil
    }

    /// La pochette (image) d'un autre morceau du même album, gardée en mémoire par album.
    @ObservationIgnored private var siblingCache: [String: String] = [:]
    @ObservationIgnored private var siblingCacheRevision = -1
    private func siblingStill(_ t: Track) -> String? {
        if siblingCacheRevision != artworkRevision || siblingCache.isEmpty {
            var map: [String: String] = [:]
            for x in tracks where !x.album.isEmpty && map[x.albumKey] == nil {
                if let c = x.customArtwork, (x.customKind ?? .image) == .image { map[x.albumKey] = c }
                else if let e = x.embeddedArtwork { map[x.albumKey] = e }
            }
            siblingCache = map
            siblingCacheRevision = artworkRevision
        }
        return siblingCache[t.albumKey]
    }

    /// Le morceau a-t-il une pochette à lui (fichier audio, choisie, ou animée) ?
    private func hasOwnArtwork(_ t: Track) -> Bool {
        t.customArtwork != nil || t.embeddedArtwork != nil || t.motionArtwork != nil
    }

    private static func motionKey(_ albumID: String) -> String { "motion|" + albumID }

    /// La pochette animée choisie pour un album (anciennes versions : rangée à la place de la normale).
    private func albumMotion(_ albumID: String) -> AlbumCoverFile? {
        if let m = albumCovers[Self.motionKey(albumID)] { return m }
        if let c = albumCovers[albumID], c.kind != .image { return c }
        return nil
    }

    private func albumStill(_ albumID: String) -> AlbumCoverFile? {
        if let c = albumCovers[albumID], c.kind == .image { return c }
        return nil
    }

    /// La pochette animée (vidéo ou GIF), si le morceau en a une.
    func motion(_ t: Track) -> (url: URL, kind: ArtworkKind)? {
        if let m = t.motionArtwork { return (Self.artDir.appendingPathComponent(m), t.motionKind ?? .video) }
        // Anciennes versions : la pochette animée était rangée à la place de la pochette normale.
        if let c = t.customArtwork, let k = t.customKind, k != .image { return (Self.artDir.appendingPathComponent(c), k) }
        if !hasOwnArtwork(t), let m = albumMotion(t.albumKey) { return (Self.artDir.appendingPathComponent(m.file), m.kind) }
        return nil
    }

    /// La pochette à montrer : la normale ; s'il n'y en a pas, l'animée.
    func artworkURL(_ t: Track) -> URL? { stillURL(t) ?? motion(t)?.url }

    /// Type du fichier renvoyé par `artworkURL`.
    func artworkKind(_ t: Track) -> ArtworkKind {
        stillURL(t) != nil ? .image : (motion(t)?.kind ?? .image)
    }

    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }

    /// Les albums, recalculés seulement quand les morceaux ou les pochettes changent
    /// (avant : à chaque affichage, ce qui faisait ramer les pages pendant le défilement).
    var albums: [AlbumInfo] {
        _ = tracks.count
        let key = "\(tracksRevision)-\(artworkRevision)"
        if let c = albumsCache, c.key == key { return c.value }
        let value = computeAlbums()
        albumsCache = (key, value)
        return value
    }

    private func computeAlbums() -> [AlbumInfo] {
        Dictionary(grouping: tracks, by: \.albumKey).map { key, list in
            let sorted = list.sorted {
                if $0.trackNumber != $1.trackNumber { return ($0.trackNumber == 0 ? Int.max : $0.trackNumber) < ($1.trackNumber == 0 ? Int.max : $1.trackNumber) }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            return AlbumInfo(id: key, title: sorted[0].displayAlbum, artist: sorted[0].displayArtist,
                             year: sorted.map(\.year).max() ?? 0, tracks: sorted,
                             coverTrack: albumCoverTrack(key, sorted))
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func album(_ id: String) -> AlbumInfo? { albums.first { $0.id == id } }

    // MARK: Albums exposés dans la Collection

    /// Albums que tu as cochés pour la Collection. Par défaut, aucun : c'est toi qui choisis.
    private(set) var shownInCollection: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "shownInCollection") ?? [])

    /// Les albums rangés dans la Collection (ceux que tu as cochés).
    var exposedAlbums: [AlbumInfo] { albums.filter { shownInCollection.contains($0.id) } }

    func isExposed(_ albumID: String) -> Bool { shownInCollection.contains(albumID) }

    func setExposed(_ albumID: String, _ on: Bool) {
        if on { shownInCollection.insert(albumID) } else {
            shownInCollection.remove(albumID)
            // Rangé : il retrouve son blister neuf la prochaine fois qu'il est exposé.
            setSealed(albumID, true)
        }
        UserDefaults.standard.set(Array(shownInCollection), forKey: "shownInCollection")
    }

    func setAllExposed(_ on: Bool) {
        shownInCollection = on ? Set(albums.map(\.id)) : []
        if !on {
            unwrappedAlbums = []
            UserDefaults.standard.set([String](), forKey: "unwrappedAlbums")
        }
        UserDefaults.standard.set(Array(shownInCollection), forKey: "shownInCollection")
    }

    /// Prix que tu as choisis (sinon un prix de disquaire est proposé).
    private(set) var customPrices: [String: Double] =
        (UserDefaults.standard.dictionary(forKey: "customPrices") as? [String: Double]) ?? [:]

    func setPrice(_ price: Double?, for albumID: String) {
        if let price, price > 0 { customPrices[albumID] = (price * 100).rounded() / 100 } else { customPrices[albumID] = nil }
        UserDefaults.standard.set(customPrices, forKey: "customPrices")
        artworkRevision += 1
    }

    /// Albums dont tu as déjà retiré le blister (le film plastique) dans la Collection.
    private(set) var unwrappedAlbums: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "unwrappedAlbums") ?? [])

    func isSealed(_ albumID: String) -> Bool { !unwrappedAlbums.contains(albumID) }

    func setSealed(_ albumID: String, _ sealed: Bool) {
        if sealed { unwrappedAlbums.remove(albumID) } else { unwrappedAlbums.insert(albumID) }
        UserDefaults.standard.set(Array(unwrappedAlbums), forKey: "unwrappedAlbums")
    }

    /// La pochette officielle d'un album, qui ne suit pas la pochette changée d'un seul morceau :
    /// 1. celle choisie pour l'album ; 2. celle appliquée à tous ses morceaux ;
    /// 3. la pochette d'origine (celle du fichier audio) ; 4. sinon celle du premier morceau.
    private func albumCoverTrack(_ key: String, _ list: [Track]) -> Track? {
        guard let base = baseCoverTrack(list) else { return nil }
        let still = albumStill(key), moving = albumMotion(key)
        guard still != nil || moving != nil else { return base }
        // Les deux cohabitent : la normale partout, l'animée là où l'animation est permise.
        var t = base
        if let still {
            t.customArtwork = still.file
            t.customKind = .image
        } else if t.customKind != nil && t.customKind != .image {
            t.customArtwork = nil
            t.customKind = nil
        }
        if let moving {
            t.motionArtwork = moving.file
            t.motionKind = moving.kind
        }
        return t
    }

    private func baseCoverTrack(_ list: [Track]) -> Track? {
        guard let first = list.first else { return nil }
        if let shared = first.customArtwork, list.allSatisfy({ $0.customArtwork == shared }) {
            return first
        }
        if let shared = first.motionArtwork, list.allSatisfy({ $0.motionArtwork == shared }) {
            return first
        }
        if let original = list.first(where: { $0.embeddedArtwork != nil }) {
            var t = original
            t.motionArtwork = nil
            t.motionKind = nil
            t.customArtwork = nil
            t.customKind = nil
            return t
        }
        return first
    }

    func hasAlbumCover(_ albumID: String) -> Bool { albumStill(albumID) != nil }
    func hasAlbumMotion(_ albumID: String) -> Bool { albumMotion(albumID) != nil }

    func resetAlbumMotion(_ albumID: String) {
        var removed: AlbumCoverFile?
        if let m = albumCovers.removeValue(forKey: Self.motionKey(albumID)) { removed = m }
        else if let c = albumCovers[albumID], c.kind != .image {
            albumCovers.removeValue(forKey: albumID)
            removed = c
        }
        guard let old = removed else { return }
        saveAlbumCovers()
        cleanupArtwork(old.file)
        artworkRevision += 1
        message = "Pochette animée de l’album retirée"
    }

    func setAlbumCover(_ albumID: String, image: UIImage) {
        guard let name = saveImage(image, prefix: "album-") else {
            message = "Impossible d’enregistrer cette image"
            return
        }
        assignAlbumCover(name, kind: .image, to: albumID)
    }

    func setAlbumCover(_ albumID: String, file: URL, kind: ArtworkKind) {
        let ext = file.pathExtension.isEmpty ? (kind == .video ? "mov" : "gif") : file.pathExtension.lowercased()
        let name = "album-" + UUID().uuidString + "." + ext
        do {
            try FileManager.default.copyItem(at: file, to: Self.artDir.appendingPathComponent(name))
        } catch {
            message = "Impossible d’importer ce fichier"
            return
        }
        assignAlbumCover(name, kind: kind, to: albumID)
    }

    func setAlbumCover(_ albumID: String, data: Data, ext: String, kind: ArtworkKind) {
        let name = "album-" + UUID().uuidString + "." + ext
        do {
            try data.write(to: Self.artDir.appendingPathComponent(name), options: .atomic)
        } catch {
            message = "Impossible d’enregistrer ce fichier"
            return
        }
        assignAlbumCover(name, kind: kind, to: albumID)
    }

    func resetAlbumCover(_ albumID: String) {
        guard albumStill(albumID) != nil, let old = albumCovers.removeValue(forKey: albumID) else { return }
        saveAlbumCovers()
        cleanupArtwork(old.file)
        artworkRevision += 1
        message = "Pochette de l’album rétablie"
    }

    private func assignAlbumCover(_ name: String, kind: ArtworkKind, to albumID: String) {
        // Image → pochette normale ; vidéo ou GIF → pochette animée. Les deux restent en place.
        let key = kind == .image ? albumID : Self.motionKey(albumID)
        // Anciennes versions : une vidéo rangée à la place de la normale passe à sa vraie place.
        if let legacy = albumCovers[albumID], legacy.kind != .image {
            albumCovers.removeValue(forKey: albumID)
            if albumCovers[Self.motionKey(albumID)] == nil { albumCovers[Self.motionKey(albumID)] = legacy }
        }
        let old = albumCovers[key]
        albumCovers[key] = AlbumCoverFile(file: name, kind: kind)
        saveAlbumCovers()
        if let old { cleanupArtwork(old.file) }
        artworkRevision += 1
        message = "Pochette de l’album mise à jour"
    }

    private func saveAlbumCovers() {
        guard let data = try? JSONEncoder().encode(albumCovers) else { return }
        try? data.write(to: Self.albumCoversURL, options: .atomic)
    }

    func setExplicit(_ id: UUID, _ on: Bool) {
        guard let i = tracks.firstIndex(where: { $0.id == id }), tracks[i].explicit != on else { return }
        tracks[i].explicit = on
        save()
    }

    var artists: [ArtistInfo] {
        let allAlbums = albums
        return Dictionary(grouping: tracks, by: { $0.displayArtist.lowercased() }).map { key, list in
            ArtistInfo(id: key, name: list[0].displayArtist,
                       tracks: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending },
                       albums: allAlbums.filter { $0.artist.lowercased() == key })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func artist(_ id: String) -> ArtistInfo? { artists.first { $0.id == id } }

    var recentlyAdded: [AlbumInfo] {
        Array(albums.sorted { $0.latestAdd > $1.latestAdd }.prefix(12))
    }

    var recentlyPlayed: [Track] {
        Array(tracks.filter { $0.lastPlayed != nil }.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }.prefix(25))
    }

    var favorites: [Track] { tracks.filter(\.isFavorite) }

    var sortedPlaylists: [Playlist] {
        playlists.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func sorted(_ list: [Track], by sort: SongSort) -> [Track] {
        switch sort {
        case .title:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return list.sorted {
                let c = $0.displayArtist.localizedStandardCompare($1.displayArtist)
                return c == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : c == .orderedAscending
            }
        case .album:
            return list.sorted {
                let c = $0.displayAlbum.localizedStandardCompare($1.displayAlbum)
                return c == .orderedSame ? $0.trackNumber < $1.trackNumber : c == .orderedAscending
            }
        case .recent:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .mostPlayed:
            return list.sorted { $0.playCount > $1.playCount }
        }
    }

    func albumTrackIDs(of t: Track) -> Set<UUID> {
        guard !t.album.isEmpty else { return [t.id] }
        return Set(tracks.filter { $0.albumKey == t.albumKey }.map(\.id))
    }

    // MARK: Images

    /// Image fixe de la pochette. Pour une pochette animée (vidéo ou GIF), c'est la pochette
    /// d'origine du morceau ; s'il n'y en a pas, l'image la plus lumineuse de l'animation
    /// (jamais une image noire de début de vidéo).
    func image(for t: Track) -> UIImage? {
        guard let url = artworkURL(t) else { return nil }
        let key = url.lastPathComponent as NSString
        if let cached = images.object(forKey: key) { return cached }
        var img: UIImage?
        let kind = artworkKind(t)
        if kind == .video || kind == .gif {
            if let e = t.embeddedArtwork {
                img = UIImage(contentsOfFile: Self.artDir.appendingPathComponent(e).path)
            }
            if img == nil {
                img = kind == .video ? Self.bestVideoFrame(url) : Self.bestGIFFrame(url)
            }
        } else {
            img = UIImage(contentsOfFile: url.path)
        }
        if let img { images.setObject(img, forKey: key) }
        return img
    }

    /// Plusieurs images de la vidéo sont comparées : on garde la plus lumineuse et colorée.
    private static func bestVideoFrame(_ url: URL) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1000, height: 1000)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let total = max(0.2, asset.duration.seconds.isFinite ? asset.duration.seconds : 1)
        var best: (UIImage, CGFloat)?
        for f in [0.12, 0.3, 0.5, 0.7, 0.88] {
            guard let cg = try? gen.copyCGImage(at: CMTime(seconds: total * f, preferredTimescale: 600), actualTime: nil) else { continue }
            let img = UIImage(cgImage: cg)
            let score = Palette.liveliness(of: img)
            if best == nil || score > best!.1 { best = (img, score) }
        }
        return best?.0
    }

    private static func bestGIFFrame(_ url: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return UIImage(contentsOfFile: url.path) }
        let count = CGImageSourceGetCount(src)
        guard count > 1 else { return UIImage(contentsOfFile: url.path) }
        var best: (UIImage, CGFloat)?
        for f in [0.0, 0.25, 0.5, 0.75] {
            guard let cg = CGImageSourceCreateImageAtIndex(src, min(count - 1, Int(Double(count) * f)), nil) else { continue }
            let img = UIImage(cgImage: cg)
            let score = Palette.liveliness(of: img)
            if best == nil || score > best!.1 { best = (img, score) }
        }
        return best?.0
    }

    /// Fond flou déjà calculé une fois (bien plus léger qu'un flou recalculé à chaque image).
    func backdrop(for t: Track) -> UIImage? {
        guard let url = artworkURL(t) else { return nil }
        let key = ("blur-" + url.lastPathComponent) as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let thumb = thumbnail(for: t), let cg = thumb.cgImage else { return nil }
        let source = CIImage(cgImage: cg)
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: 9).cropped(to: source.extent)
        guard let out = Self.ciContext.createCGImage(blurred, from: source.extent) else { return nil }
        let img = UIImage(cgImage: out)
        images.setObject(img, forKey: key)
        return img
    }

    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func thumbnail(for t: Track) -> UIImage? {
        guard let url = artworkURL(t) else { return nil }
        let key = ("thumb-" + url.lastPathComponent) as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let full = image(for: t) else { return nil }
        let scale = 180 / max(full.size.width, full.size.height, 1)
        let size = CGSize(width: full.size.width * min(scale, 1), height: full.size.height * min(scale, 1))
        let thumb = full.preparingThumbnail(of: size) ?? full
        images.setObject(thumb, forKey: key)
        return thumb
    }

    /// Couleur qui domine la pochette (fond d'une page d'album).
    func dominantColor(for t: Track) -> Color? {
        guard let url = artworkURL(t) else { return nil }
        let key = "dom-" + url.lastPathComponent
        if let p = palettes[key]?.first { return p }
        guard let img = thumbnail(for: t) else { return nil }
        let c = Palette.dominant(of: img)
        palettes[key] = [c]
        return c
    }

    /// Couleur du bas de la pochette, pour un fond qui la continue exactement.
    func edgeColor(for t: Track) -> Color? {
        guard let url = artworkURL(t) else { return nil }
        let key = "edge-" + url.lastPathComponent
        if let p = palettes[key]?.first { return p }
        guard let img = thumbnail(for: t) else { return nil }
        let c = Palette.bottomEdge(of: img)
        palettes[key] = [c]
        return c
    }

    func palette(for t: Track) -> [Color] {
        guard let url = artworkURL(t) else { return Palette.defaults }
        let key = url.lastPathComponent
        if let p = palettes[key] { return p }
        guard let img = thumbnail(for: t) else { return Palette.defaults }
        let p = Palette.colors(from: img)
        palettes[key] = p
        return p
    }

    // MARK: Import

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }
        let lyricFiles = urls.filter { $0.pathExtension.lowercased() == "lrc" }
        let audioFiles = urls.filter { $0.pathExtension.lowercased() != "lrc" }
        var added = 0
        var pairs: [(file: String, id: UUID)] = []
        for url in audioFiles {
            let scoped = url.startAccessingSecurityScopedResource()
            let t = await importOne(url, move: false)
            if scoped { url.stopAccessingSecurityScopedResource() }
            if let t { tracks.append(t); added += 1; pairs.append((url.lastPathComponent, t.id)) }
        }
        var lyricsAdded = 0
        for url in lyricFiles {
            let scoped = url.startAccessingSecurityScopedResource()
            if attachLyricsFile(url) { lyricsAdded += 1 }
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        finishImport(added, total: audioFiles.count)
        // Comme pour l'envoi Wi-Fi : album, pochette et paroles cherchés tout seuls.
        onImported?(pairs, audioFiles.map(\.lastPathComponent))
        if lyricsAdded > 0 && added == 0 {
            message = lyricsAdded == 1 ? "Paroles ajoutées" : "Paroles ajoutées à \(lyricsAdded) morceaux"
        } else if !lyricFiles.isEmpty && lyricsAdded == 0 && audioFiles.isEmpty {
            message = "Aucun morceau ne correspond à ces paroles"
        }
    }

    /// Ajoute les paroles d'un fichier .lrc au morceau qui porte le même nom.
    @discardableResult
    private func attachLyricsFile(_ url: URL) -> Bool {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)),
              !text.isEmpty else { return false }
        let fromName = Self.parseFileName(url.deletingPathExtension().lastPathComponent)
        let fromTags = LyricsParser.tags(text)
        let candidates: [(title: String, artist: String)] = [
            (fromName.title, fromName.artist),
            (fromTags.title ?? "", fromTags.artist ?? "")
        ]
        for c in candidates where !c.title.isEmpty {
            let sameTitle = tracks.indices.filter {
                tracks[$0].title.compare(c.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
            let match = sameTitle.first { c.artist.isEmpty || tracks[$0].artist.localizedCaseInsensitiveContains(c.artist) } ?? sameTitle.first
            if let i = match {
                tracks[i].lyrics = text
                save()
                return true
            }
        }
        return false
    }

    /// Ajoute un remix (fichier créé par le Studio) à la bibliothèque, avec la pochette du son d'origine.
    @discardableResult
    func addRemix(_ file: URL, from original: Track, title: String) async -> Track? {
        guard var t = await importOne(file, move: true) else { return nil }
        t.title = title
        t.artist = original.artist
        t.album = "Remixes"
        t.year = Calendar.current.component(.year, from: Date())
        t.embeddedArtwork = original.embeddedArtwork
        t.customArtwork = original.customArtwork
        t.customKind = original.customKind
        t.explicit = original.explicit
        t.lyrics = nil
        t.games = []
        tracks.append(t)
        save()
        artworkRevision += 1
        message = "Remix ajouté à ta bibliothèque"
        return t
    }

    func setLyrics(_ id: UUID, _ text: String?) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[i].lyrics = (clean?.isEmpty ?? true) ? nil : clean
        save()
    }

    /// « 01 - Artiste - Titre » → numéro, artiste, titre.
    static func parseFileName(_ name: String) -> (number: Int, artist: String, title: String) {
        var base = name
        var number = 0
        if let r = base.range(of: #"^\d{1,3}(?=[ ._-])"#, options: .regularExpression) {
            number = Int(base[r]) ?? 0
            base = String(base[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        }
        let parts = base.components(separatedBy: " - ")
        if parts.count > 1 {
            return (number, parts[0].trimmingCharacters(in: .whitespaces),
                    parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces))
        }
        return (number, "", base)
    }

    /// Importe ce qui a été déposé dans le dossier « Platine » (Fichiers ou iTunes sur PC).
    /// Prévenu après chaque import du dossier Platine : morceaux ajoutés, et tous les fichiers traités.
    @ObservationIgnored var onImported: (([(file: String, id: UUID)], [String]) -> Void)?

    /// Importe ce qui a été déposé dans le dossier Platine.
    /// Renvoie, pour chaque morceau ajouté, le nom du fichier d'origine et le morceau créé.
    @discardableResult
    func scanInbox() async -> [(file: String, id: UUID)] {
        guard !isImporting else { return [] }
        let fm = FileManager.default
        var found: [URL] = []
        for dir in [Self.inbox, Self.inbox.appendingPathComponent("Inbox")] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            found += items.filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) }
        }
        var lyricFiles: [URL] = []
        for dir in [Self.inbox, Self.inbox.appendingPathComponent("Inbox")] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            lyricFiles += items.filter { $0.pathExtension.lowercased() == "lrc" }
        }
        guard !found.isEmpty || !lyricFiles.isEmpty else { return [] }
        isImporting = true
        defer { isImporting = false }
        var added: [(file: String, id: UUID)] = []
        for url in found {
            if let t = await importOne(url, move: true) {
                tracks.append(t)
                added.append((url.lastPathComponent, t.id))
            }
        }
        for url in lyricFiles where attachLyricsFile(url) {
            try? fm.removeItem(at: url)
        }
        finishImport(added.count, total: found.count)
        onImported?(added, found.map(\.lastPathComponent))
        return added
    }

    /// Complète les infos manquantes d'un morceau (album, année, numéro), sans toucher à ce qui est déjà rempli.
    func fillInfo(_ id: UUID, album: String?, year: Int?, trackNumber: Int?, artist: String? = nil) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        if let album, !album.isEmpty, tracks[i].album.isEmpty { tracks[i].album = album; changed = true }
        if let year, year > 0, tracks[i].year == 0 { tracks[i].year = year; changed = true }
        if let trackNumber, trackNumber > 0, tracks[i].trackNumber == 0 { tracks[i].trackNumber = trackNumber; changed = true }
        if let artist, !artist.isEmpty, tracks[i].artist.isEmpty { tracks[i].artist = artist; changed = true }
        guard changed else { return }
        sortTracks()
        save()
    }

    private func finishImport(_ added: Int, total: Int) {
        sortTracks()
        save()
        if added == 0 && total > 0 {
            message = "Ces fichiers ne sont pas lisibles"
        } else if added > 0 {
            message = added == 1 ? "1 morceau ajouté" : "\(added) morceaux ajoutés"
        }
    }

    private func importOne(_ src: URL, move: Bool) async -> Track? {
        let fm = FileManager.default
        let ext = src.pathExtension.lowercased()
        let name = UUID().uuidString + "." + (ext.isEmpty ? "m4a" : ext)
        let dest = Self.musicDir.appendingPathComponent(name)
        do {
            if move { try fm.moveItem(at: src, to: dest) } else { try fm.copyItem(at: src, to: dest) }
        } catch {
            return nil
        }

        let asset = AVURLAsset(url: dest)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard playable else {
            try? fm.removeItem(at: dest)
            return nil
        }

        // Nom de fichier « 01 - Artiste - Titre » en secours.
        let fromName = Self.parseFileName(src.deletingPathExtension().lastPathComponent)
        let trackNumber = fromName.number
        var title = fromName.title
        var artist = fromName.artist
        var album = ""
        var year = 0

        var artName: String?
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { title = v }
                case .commonKeyArtist:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { artist = v }
                case .commonKeyAlbumName:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { album = v }
                case .commonKeyCreationDate:
                    if let v = try? await item.load(.stringValue), let y = Int(v.prefix(4)) { year = y }
                case .commonKeyArtwork:
                    if artName == nil, let data = try? await item.load(.dataValue), let img = UIImage(data: data) {
                        artName = saveImage(img)
                    }
                default:
                    break
                }
            }
        }

        let lyricsValue: String? = (try? await asset.load(.lyrics)) ?? nil
        var duration = 0.0
        if let d = try? await asset.load(.duration), d.seconds.isFinite { duration = d.seconds }

        // Reprend la pochette d'un morceau du même album si celui-ci n'en a pas.
        if artName == nil, !album.isEmpty,
           let sibling = tracks.first(where: { $0.album == album && $0.artist == artist && $0.embeddedArtwork != nil }) {
            artName = sibling.embeddedArtwork
        }

        return Track(title: title, artist: artist, album: album, trackNumber: trackNumber, year: year,
                     duration: duration, audioFile: name, embeddedArtwork: artName,
                     lyrics: (lyricsValue?.isEmpty ?? true) ? nil : lyricsValue)
    }

    // MARK: Modifier les infos

    func updateInfo(_ id: UUID, title: String, artist: String, album: String, trackNumber: Int, year: Int, lyrics: String) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        let oldArtistKey = tracks[i].displayArtist.lowercased()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[i].title = cleanTitle.isEmpty ? tracks[i].title : cleanTitle
        tracks[i].artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[i].album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[i].trackNumber = max(0, trackNumber)
        tracks[i].year = max(0, year)
        let cleanLyrics = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks[i].lyrics = cleanLyrics.isEmpty ? nil : cleanLyrics
        carryArtistImage(from: oldArtistKey, to: tracks[i].displayArtist.lowercased())
        sortTracks()
        save()
        message = "Infos enregistrées"
    }

    /// Renomme un artiste sur tous ses morceaux. Renvoie le nouvel identifiant de l'artiste.
    @discardableResult
    func renameArtist(_ artistID: String, to name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return artistID }
        for i in tracks.indices where tracks[i].displayArtist.lowercased() == artistID {
            tracks[i].artist = clean
        }
        let newID = clean.lowercased()
        carryArtistImage(from: artistID, to: newID)
        save()
        message = "Artiste renommé"
        return newID
    }

    /// Renomme un album (et son artiste) sur tous ses morceaux. Renvoie le nouvel identifiant de l'album.
    @discardableResult
    func renameAlbum(_ albumID: String, title: String, artist: String) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        var newID = albumID
        for i in tracks.indices where tracks[i].albumKey == albumID {
            let oldArtistKey = tracks[i].displayArtist.lowercased()
            if !cleanTitle.isEmpty { tracks[i].album = cleanTitle }
            if !cleanArtist.isEmpty { tracks[i].artist = cleanArtist }
            carryArtistImage(from: oldArtistKey, to: tracks[i].displayArtist.lowercased())
            newID = tracks[i].albumKey
        }
        if newID != albumID {
            if let c = albumCovers.removeValue(forKey: albumID) { albumCovers[newID] = c }
            if let m = albumCovers.removeValue(forKey: Self.motionKey(albumID)) { albumCovers[Self.motionKey(newID)] = m }
            saveAlbumCovers()
        }
        if newID != albumID, let f = albumFormats.removeValue(forKey: albumID) {
            albumFormats[newID] = f
            saveFormats()
        }
        if newID != albumID, let st = albumStickers.removeValue(forKey: albumID) {
            albumStickers[newID] = st
            saveStickers()
        }
        save()
        message = "Album modifié"
        return newID
    }

    // MARK: Collection

    func format(of albumID: String, default fallback: AlbumFormat) -> AlbumFormat {
        // Les cassettes ont été retirées : tous les albums sont des CD, les bandes-son des jeux.
        return .cd
    }

    func setFormat(_ format: AlbumFormat, for albumID: String) {
        albumFormats[albumID] = format.rawValue
        saveFormats()
    }

    /// Stickers d'un album : ceux posés à la main, puis (si l'option est activée) ceux gagnés.
    func badges(for album: AlbumInfo) -> [AlbumBadge] {
        var result = stickers(for: album.id)
        guard autoStickers else { return result }
        for b in earnedBadges(for: album) where !result.contains(b) { result.append(b) }
        return Array(result.prefix(4))
    }

    func stickers(for albumID: String) -> [AlbumBadge] {
        (albumStickers[albumID] ?? []).compactMap(AlbumBadge.init(rawValue:))
    }

    /// Pose ou retire un sticker (6 au maximum par album).
    func toggleSticker(_ badge: AlbumBadge, for albumID: String) {
        var list = albumStickers[albumID] ?? []
        if let i = list.firstIndex(of: badge.rawValue) {
            list.remove(at: i)
        } else {
            if list.count >= 6 { list.removeFirst() }
            list.append(badge.rawValue)
        }
        albumStickers[albumID] = list.isEmpty ? nil : list
        saveStickers()
    }

    /// Tes stickers posés sur cet album.
    func customStickers(for albumID: String) -> [CustomSticker] {
        let keys = albumStickers[albumID] ?? []
        return keys.compactMap { key in customStickers.first { $0.key == key } }
    }

    /// Liste brute (sert à savoir quand reconstruire le modèle 3D).
    func stickerKeys(for albumID: String) -> [String] { albumStickers[albumID] ?? [] }

    func toggleCustomSticker(_ sticker: CustomSticker, for albumID: String) {
        var list = albumStickers[albumID] ?? []
        if let i = list.firstIndex(of: sticker.key) {
            list.remove(at: i)
        } else {
            if list.count >= 6 { list.removeFirst() }
            list.append(sticker.key)
        }
        albumStickers[albumID] = list.isEmpty ? nil : list
        saveStickers()
    }

    func customStickerImage(_ sticker: CustomSticker) -> UIImage? {
        let key = sticker.file as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let img = UIImage(contentsOfFile: Self.artDir.appendingPathComponent(sticker.file).path) else { return nil }
        images.setObject(img, forKey: key)
        return img
    }

    /// Crée un sticker à partir d'une image (déjà recadrée).
    @discardableResult
    func addCustomSticker(_ image: UIImage, finish: StickerFinish, round: Bool,
                          bordered: Bool = true, cutout: Bool = false) -> CustomSticker? {
        let side: CGFloat = 600
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false   // garde la transparence d'un sticker détouré
        let resized = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let data = resized.pngData() else { return nil }
        let name = "sticker-" + UUID().uuidString + ".png"
        do { try data.write(to: Self.artDir.appendingPathComponent(name), options: .atomic) } catch { return nil }
        let sticker = CustomSticker(file: name, finish: finish, round: round, bordered: bordered, cutout: cutout)
        customStickers.append(sticker)
        saveCustomStickers()
        return sticker
    }

    func deleteCustomSticker(_ sticker: CustomSticker) {
        customStickers.removeAll { $0.id == sticker.id }
        for (album, list) in albumStickers {
            let kept = list.filter { $0 != sticker.key }
            albumStickers[album] = kept.isEmpty ? nil : kept
        }
        try? FileManager.default.removeItem(at: Self.artDir.appendingPathComponent(sticker.file))
        saveCustomStickers()
        saveStickers()
    }

    // MARK: Position des stickers

    /// Clés des stickers affichés sur un album, dans l'ordre (gagnés/choisis puis les tiens).
    func stickerOrder(for album: AlbumInfo, badges: [AlbumBadge]) -> [String] {
        badges.map(\.rawValue) + customStickers(for: album.id).map(\.key)
    }

    func placement(_ key: String, index: Int, albumID: String) -> StickerPlacement {
        stickerPlacements[albumID]?[key] ?? .standard(index)
    }

    func setPlacements(_ map: [String: StickerPlacement], for albumID: String) {
        stickerPlacements[albumID] = map.isEmpty ? nil : map
        savePlacements()
        artworkRevision += 1
    }

    /// Résumé des positions (sert à savoir quand redessiner la jaquette en 3D).
    func placementSignature(_ albumID: String) -> String {
        guard let map = stickerPlacements[albumID] else { return "" }
        var parts: [String] = []
        for key in map.keys.sorted() {
            let value: String = map[key]?.signature ?? ""
            parts.append(key + "=" + value)
        }
        return parts.joined(separator: ";")
    }

    private func savePlacements() {
        guard let data = try? JSONEncoder().encode(stickerPlacements) else { return }
        try? data.write(to: Self.placementsURL, options: .atomic)
    }

    // MARK: Dos, tranche et disque personnalisés

    /// `kind` : « back » (dos du boîtier), « spine » (tranche) ou « disc » (disque).
    func extraImageName(_ kind: String, _ key: String) -> String? {
        extraImages[kind + "|" + key]
    }

    func extraImage(_ kind: String, _ key: String) -> UIImage? {
        guard let name = extraImageName(kind, key) else { return nil }
        let cacheKey = name as NSString
        if let cached = images.object(forKey: cacheKey) { return cached }
        guard let img = UIImage(contentsOfFile: Self.artDir.appendingPathComponent(name).path) else { return nil }
        images.setObject(img, forKey: cacheKey)
        return img
    }

    func setExtraImage(_ image: UIImage, kind: String, key: String) {
        let maxSide: CGFloat = 3000
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: target).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        guard let data = resized.jpegData(compressionQuality: 0.9) else { return }
        let name = kind + "-" + UUID().uuidString + ".jpg"
        do { try data.write(to: Self.artDir.appendingPathComponent(name), options: .atomic) } catch { return }
        resetExtraImage(kind, key, notify: false)
        extraImages[kind + "|" + key] = name
        saveExtraImages()
        artworkRevision += 1
    }

    func resetExtraImage(_ kind: String, _ key: String, notify: Bool = true) {
        guard let old = extraImages.removeValue(forKey: kind + "|" + key) else { return }
        try? FileManager.default.removeItem(at: Self.artDir.appendingPathComponent(old))
        saveExtraImages()
        if notify { artworkRevision += 1 }
    }

    private func saveExtraImages() {
        guard let data = try? JSONEncoder().encode(extraImages) else { return }
        try? data.write(to: Self.extraImagesURL, options: .atomic)
    }

    /// Duplique un de tes stickers (nouvelle copie, posée sur l'album).
    @discardableResult
    func duplicateCustomSticker(_ sticker: CustomSticker, for albumID: String) -> CustomSticker? {
        guard let img = customStickerImage(sticker),
              let copy = addCustomSticker(img, finish: sticker.finish, round: sticker.round,
                                          bordered: sticker.bordered, cutout: sticker.cutout) else { return nil }
        toggleCustomSticker(copy, for: albumID)
        return copy
    }

    /// Retire un sticker (gagné, choisi ou à toi) de cet album.
    func removeSticker(_ key: String, from albumID: String) {
        var list = albumStickers[albumID] ?? []
        list.removeAll { $0 == key }
        albumStickers[albumID] = list.isEmpty ? nil : list
        saveStickers()
    }

    private func saveCustomStickers() {
        guard let data = try? JSONEncoder().encode(customStickers) else { return }
        try? data.write(to: Self.customStickersURL, options: .atomic)
    }

    func clearStickers(for albumID: String) {
        albumStickers[albumID] = nil
        saveStickers()
    }

    private func saveStickers() {
        guard let data = try? JSONEncoder().encode(albumStickers) else { return }
        try? data.write(to: Self.stickersURL, options: .atomic)
    }

    /// Badges gagnés : or et platine selon les écoutes de l'album, favori, nouveauté.
    func earnedBadges(for album: AlbumInfo) -> [AlbumBadge] {
        var result: [AlbumBadge] = []
        let plays = album.tracks.reduce(0) { $0 + $1.playCount }
        if plays >= 100 { result.append(.platinum) } else if plays >= 50 { result.append(.gold) }
        if album.tracks.contains(where: \.isFavorite) { result.append(.favorite) }
        if album.latestAdd > Date().addingTimeInterval(-14 * 24 * 3600) { result.append(.new) }
        return result
    }

    private func saveFormats() {
        guard let data = try? JSONEncoder().encode(albumFormats) else { return }
        try? data.write(to: Self.formatsURL, options: .atomic)
    }

    // MARK: Photos d'artiste

    func artistImage(_ artistID: String) -> UIImage? {
        guard let name = artistImages[artistID] else { return nil }
        let key = name as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let img = UIImage(contentsOfFile: Self.artDir.appendingPathComponent(name).path) else { return nil }
        images.setObject(img, forKey: key)
        return img
    }

    func setArtistImage(_ artistID: String, image: UIImage) {
        guard let name = saveImage(image, prefix: "artist-") else {
            message = "Impossible d’enregistrer cette photo"
            return
        }
        let old = artistImages[artistID]
        artistImages[artistID] = name
        if let old { removeArtistFile(old) }
        saveArtists()
        message = "Photo de l’artiste mise à jour"
    }

    func resetArtistImage(_ artistID: String) {
        guard let old = artistImages.removeValue(forKey: artistID) else { return }
        removeArtistFile(old)
        saveArtists()
        message = "Photo retirée"
    }

    /// Garde la photo d'un artiste quand son nom change.
    private func carryArtistImage(from oldID: String, to newID: String) {
        guard oldID != newID, let name = artistImages[oldID] else { return }
        // Si d'autres morceaux portent encore l'ancien nom, la photo reste aussi sur l'ancien artiste.
        let stillUsed = tracks.contains { $0.displayArtist.lowercased() == oldID }
        if artistImages[newID] == nil { artistImages[newID] = name }
        if !stillUsed { artistImages[oldID] = nil }
        saveArtists()
    }

    private func removeArtistFile(_ name: String) {
        // Ne supprime le fichier que si plus aucun artiste ne l'utilise.
        guard !artistImages.values.contains(name) else { return }
        try? FileManager.default.removeItem(at: Self.artDir.appendingPathComponent(name))
        images.removeObject(forKey: name as NSString)
    }

    // MARK: Favoris et écoutes

    func toggleFavorite(_ id: UUID) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[i].isFavorite.toggle()
        save()
        message = tracks[i].isFavorite ? "Ajouté aux favoris" : "Retiré des favoris"
    }

    func recordPlay(_ id: UUID) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[i].playCount += 1
        tracks[i].lastPlayed = Date()
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(name: String, trackIDs: [UUID] = []) -> Playlist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = Playlist(name: clean.isEmpty ? "Nouvelle playlist" : clean, trackIDs: trackIDs)
        playlists.append(p)
        savePlaylists()
        message = trackIDs.isEmpty ? "Playlist créée" : "Ajouté à « \(p.name) »"
        return p
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = clean
        savePlaylists()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        savePlaylists()
        message = "Playlist supprimée"
    }

    func togglePin(_ id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].pinned.toggle()
        savePlaylists()
    }

    func add(_ ids: [UUID], toPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs.append(contentsOf: ids)
        savePlaylists()
        message = ids.count > 1 ? "\(ids.count) morceaux ajoutés à « \(playlists[i].name) »" : "Ajouté à « \(playlists[i].name) »"
    }

    func removeFromPlaylist(_ id: UUID, offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs.remove(atOffsets: offsets)
        savePlaylists()
    }

    func movePlaylistTracks(_ id: UUID, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs.move(fromOffsets: from, toOffset: to)
        savePlaylists()
    }

    // MARK: Pochettes personnalisées

    func setCustomImage(_ ids: Set<UUID>, image: UIImage) {
        guard let name = saveImage(image, prefix: "custom-") else {
            message = "Impossible d’enregistrer cette image"
            return
        }
        assign(name, kind: .image, to: ids)
    }

    func setCustomArtwork(_ ids: Set<UUID>, file: URL, kind: ArtworkKind) {
        let ext = file.pathExtension.isEmpty ? (kind == .video ? "mov" : "gif") : file.pathExtension.lowercased()
        let name = "custom-" + UUID().uuidString + "." + ext
        do {
            try FileManager.default.copyItem(at: file, to: Self.artDir.appendingPathComponent(name))
        } catch {
            message = "Impossible d’importer ce fichier"
            return
        }
        assign(name, kind: kind, to: ids)
    }

    func setCustomArtwork(_ ids: Set<UUID>, data: Data, ext: String, kind: ArtworkKind) {
        let name = "custom-" + UUID().uuidString + "." + ext
        do {
            try data.write(to: Self.artDir.appendingPathComponent(name), options: .atomic)
        } catch {
            message = "Impossible d’enregistrer ce fichier"
            return
        }
        assign(name, kind: kind, to: ids)
    }

    func resetArtwork(_ ids: Set<UUID>) {
        for i in tracks.indices where ids.contains(tracks[i].id) {
            // La pochette normale revient à celle du fichier ; une pochette animée reste en place.
            moveLegacyMotion(i)
            let previous = tracks[i].customArtwork
            tracks[i].customArtwork = nil
            tracks[i].customKind = nil
            if let previous { cleanupArtwork(previous) }
        }
        artworkRevision += 1
        save()
        message = "Pochette d’origine rétablie"
    }

    /// Retire la pochette animée (la pochette normale reste).
    func resetMotion(_ ids: Set<UUID>) {
        for i in tracks.indices where ids.contains(tracks[i].id) {
            moveLegacyMotion(i)
            let previous = tracks[i].motionArtwork
            tracks[i].motionArtwork = nil
            tracks[i].motionKind = nil
            if let previous { cleanupArtwork(previous) }
        }
        artworkRevision += 1
        save()
        message = "Pochette animée retirée"
    }

    /// Anciennes versions : une vidéo rangée comme pochette normale passe à sa vraie place.
    private func moveLegacyMotion(_ i: Int) {
        guard let c = tracks[i].customArtwork, let k = tracks[i].customKind, k != .image, tracks[i].motionArtwork == nil else { return }
        tracks[i].motionArtwork = c
        tracks[i].motionKind = k
        tracks[i].customArtwork = nil
        tracks[i].customKind = nil
    }

    /// Une image remplace la pochette normale, une vidéo ou un GIF la pochette animée : les deux cohabitent.
    private func assign(_ name: String, kind: ArtworkKind, to ids: Set<UUID>) {
        for i in tracks.indices where ids.contains(tracks[i].id) {
            moveLegacyMotion(i)
            if kind == .image {
                let previous = tracks[i].customArtwork
                tracks[i].customArtwork = name
                tracks[i].customKind = .image
                if let previous { cleanupArtwork(previous) }
            } else {
                let previous = tracks[i].motionArtwork
                tracks[i].motionArtwork = name
                tracks[i].motionKind = kind
                if let previous { cleanupArtwork(previous) }
            }
        }
        artworkRevision += 1
        save()
        message = ids.count > 1 ? "Pochette appliquée à \(ids.count) morceaux" : "Pochette mise à jour"
    }

    // MARK: Suppression

    func remove(_ ids: Set<UUID>) {
        let gone = tracks.filter { ids.contains($0.id) }
        tracks.removeAll { ids.contains($0.id) }
        for t in gone {
            try? FileManager.default.removeItem(at: audioURL(t))
            for art in [t.customArtwork, t.embeddedArtwork].compactMap({ $0 }) { cleanupArtwork(art) }
        }
        for i in playlists.indices {
            playlists[i].trackIDs.removeAll { ids.contains($0) }
        }
        save()
        savePlaylists()
    }

    func removeAll() {
        let fm = FileManager.default
        try? fm.removeItem(at: Self.musicDir)
        try? fm.removeItem(at: Self.artDir)
        for dir in [Self.musicDir, Self.artDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        tracks = []
        playlists = []
        artistImages = [:]
        albumFormats = [:]
        saveFormats()
        albumStickers = [:]
        saveStickers()
        customStickers = []
        saveCustomStickers()
        images.removeAllObjects()
        palettes = [:]
        save()
        savePlaylists()
        saveArtists()
        message = "Bibliothèque vidée"
    }

    /// Espace occupé par la musique et les pochettes, en octets.
    func storageBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for dir in [Self.musicDir, Self.artDir] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for url in items {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    /// Supprime un fichier de pochette s'il n'est plus utilisé par aucun morceau.
    private func cleanupArtwork(_ name: String) {
        guard !tracks.contains(where: { $0.customArtwork == name || $0.embeddedArtwork == name || $0.motionArtwork == name }),
              !albumCovers.values.contains(where: { $0.file == name }) else { return }
        try? FileManager.default.removeItem(at: Self.artDir.appendingPathComponent(name))
        images.removeObject(forKey: name as NSString)
        images.removeObject(forKey: ("thumb-" + name) as NSString)
        palettes[name] = nil
    }

    // MARK: Persistance

    private func saveImage(_ image: UIImage, prefix: String = "") -> String? {
        let maxSide: CGFloat = 3000
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = resized.jpegData(compressionQuality: 0.9) else { return nil }
        let name = prefix + UUID().uuidString + ".jpg"
        do {
            try data.write(to: Self.artDir.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    private func sortTracks() {
        tracks.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func reindex() {
        var map: [UUID: Int] = [:]
        for (i, t) in tracks.enumerated() { map[t.id] = i }
        positions = map
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.indexURL),
           let list = try? JSONDecoder().decode([Track].self, from: data) {
            tracks = list.filter { FileManager.default.fileExists(atPath: Self.musicDir.appendingPathComponent($0.audioFile).path) }
            sortTracks()
        }
        if let data = try? Data(contentsOf: Self.playlistsURL),
           let list = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = list
        }
        if let data = try? Data(contentsOf: Self.formatsURL),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            albumFormats = map
        }
        if let data = try? Data(contentsOf: Self.extraImagesURL),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            extraImages = map
        }
        if let data = try? Data(contentsOf: Self.albumCoversURL),
           let map = try? JSONDecoder().decode([String: AlbumCoverFile].self, from: data) {
            albumCovers = map
        }
        if let data = try? Data(contentsOf: Self.placementsURL),
           let map = try? JSONDecoder().decode([String: [String: StickerPlacement]].self, from: data) {
            stickerPlacements = map
        }
        if let data = try? Data(contentsOf: Self.customStickersURL),
           let list = try? JSONDecoder().decode([CustomSticker].self, from: data) {
            customStickers = list
        }
        if let data = try? Data(contentsOf: Self.stickersURL),
           let map = try? JSONDecoder().decode([String: [String]].self, from: data) {
            albumStickers = map
        }
        if let data = try? Data(contentsOf: Self.artistsURL),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            artistImages = map
        }
        reindex()
    }

    private func saveArtists() {
        guard let data = try? JSONEncoder().encode(artistImages) else { return }
        try? data.write(to: Self.artistsURL, options: .atomic)
    }

    private func save() {
        reindex()
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? data.write(to: Self.indexURL, options: .atomic)
    }

    private func savePlaylists() {
        guard let data = try? JSONEncoder().encode(playlists) else { return }
        try? data.write(to: Self.playlistsURL, options: .atomic)
    }
}
// MARK: Mode démo (captures automatiques dans le simulateur)

/// Lancé avec `-demo`, Platine remplace sa bibliothèque par un album de test (son généré,
/// pochette de calibration, paroles synchronisées) pour que GitHub puisse photographier chaque écran.
enum DemoMode {
    static let args = ProcessInfo.processInfo.arguments
    static var active: Bool { args.contains("-demo") }
    /// Écran à ouvrir : home, library, search, album, player, lyrics, queue.
    static var screen: String {
        if let i = args.firstIndex(of: "-screen"), i + 1 < args.count { return args[i + 1] }
        return "home"
    }
}

extension Library {
    func installDemo() {
        tracks.removeAll()
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.musicDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: Self.artDir, withIntermediateDirectories: true)
        // Son : 197 s de silence (WAV 8 kHz mono), comme « Alpha » (1:41 / −1:36).
        let audioName = "demo-audio.wav"
        let audioURL = Self.musicDir.appendingPathComponent(audioName)
        if !fm.fileExists(atPath: audioURL.path) { try? Self.silentWAV(seconds: 197).write(to: audioURL) }
        // Pochette de calibration : fond sombre, silhouette claire à droite, repères tous les 10 %.
        let artName = "demo-cover.jpg"
        let artURL = Self.artDir.appendingPathComponent(artName)
        if !fm.fileExists(atPath: artURL.path) { try? Self.calibrationCover().jpegData(compressionQuality: 0.92)?.write(to: artURL) }
        let titles = ["Alpha", "Chemin de diamant", "C63", "Oméga", "Pyramide (feat. Damso)", "6 étoiles", "Industry Plant"]
        let lrc = """
        [00:00.00]Une première ligne qui ouvre le morceau
        [00:20.00]On avance doucement dans la nuit
        [00:50.00]Et les ombres sont plus longues sous la lune, près du quai
        [01:12.00]J'entends l'écho, j'écoute les pas
        [01:30.00]Toujours la même route, mais j'ai changé de voie
        [01:50.00]<01:50.00>Dernière <01:53.00>ligne <01:57.00>avant <02:01.00>le <02:03.00>refrain <02:09.00>
        [02:10.00]Et la suite arrive après
        """
        var list: [Track] = []
        for (i, title) in titles.enumerated() {
            var t = Track(title: title, artist: "Werenoi", album: "Pyramide 2", trackNumber: i + 1, year: 2024,
                          duration: 197, audioFile: audioName, embeddedArtwork: artName, lyrics: i == 0 ? lrc : nil)
            t.explicit = true
            t.addedAt = Date().addingTimeInterval(Double(-i))
            if DemoMode.args.contains("-motion") {
                let videoName = "demo-motion.mp4"
                let videoURL = Self.artDir.appendingPathComponent(videoName)
                if !fm.fileExists(atPath: videoURL.path) { Self.writeDemoVideo(Self.calibrationCover(), to: videoURL) }
                if fm.fileExists(atPath: videoURL.path) {
                    t.motionArtwork = videoName
                    t.motionKind = .video
                } else {
                    t.motionArtwork = artName
                    t.motionKind = .image
                }
            }
            list.append(t)
        }
        tracks = list
        if playlists.isEmpty { _ = createPlaylist(name: "Mix de la semaine", trackIDs: list.prefix(5).map(\.id)) }
    }

    /// Petite vidéo de 3 s (la pochette de test qui zoome doucement) pour essayer la pochette animée.
    /// Vidéo de démonstration « haute » (3:4), comme les pochettes animées d'Apple Music dans le lecteur.
    static var demoTallURL: URL? {
        guard DemoMode.args.contains("-tall") else { return nil }
        let url = artDir.appendingPathComponent("demo-tall.mp4")
        if !FileManager.default.fileExists(atPath: url.path) { writeDemoVideo(calibrationCover(), to: url, tall: true) }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func writeDemoVideo(_ image: UIImage, to url: URL, tall: Bool = false) {
        let side = 720
        let height = tall ? 960 : side
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        guard writer.startWriting(), let cg = image.cgImage else { return }
        writer.startSession(atSourceTime: .zero)
        let frames = 90
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { usleep(2000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, side, height, kCVPixelFormatType_32ARGB, nil, &pb)
            guard let pb else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: side, height: height, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                let z = 1 + 0.04 * sin(Double(i) / Double(frames) * .pi * 2)
                let w = Double(height) * z
                ctx.draw(cg, in: CGRect(x: (Double(side) - w) / 2, y: (Double(height) - w) / 2, width: w, height: w))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
    }

    private static func silentWAV(seconds: Int) -> Data {
        let rate = 8000, samples = rate * seconds
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + samples * 2); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(samples * 2)
        d.append(Data(count: samples * 2))
        return d
    }

    private static func calibrationCover() -> UIImage {
        let s: CGFloat = 1200
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: format).image { ctx in
            let c = ctx.cgContext
            UIColor(white: 0.03, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // Silhouettes sombres (comme les capuches)
            UIColor(red: 0.09, green: 0.1, blue: 0.13, alpha: 1).setFill()
            for (x, y, r) in [(0.18, 0.55, 0.16), (0.35, 0.35, 0.14), (0.5, 0.2, 0.12), (0.28, 0.12, 0.1)] {
                c.fillEllipse(in: CGRect(x: (x - r) * s, y: (y - r) * s, width: 2 * r * s, height: 2.6 * r * s))
            }
            // Personnage clair : tête et buste
            UIColor(white: 0.55, alpha: 1).setFill()
            c.fill(CGRect(x: 0.46 * s, y: 0.72 * s, width: 0.44 * s, height: 0.28 * s))
            UIColor(white: 0.25, alpha: 1).setFill()
            c.fillEllipse(in: CGRect(x: 0.56 * s, y: 0.52 * s, width: 0.22 * s, height: 0.24 * s))
            // Repères : lignes tous les 10 %, bords marqués
            UIColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.35).setStroke()
            c.setLineWidth(2)
            for k in 1..<10 {
                let p = CGFloat(k) / 10 * s
                c.move(to: CGPoint(x: p, y: 0)); c.addLine(to: CGPoint(x: p, y: s))
                c.move(to: CGPoint(x: 0, y: p)); c.addLine(to: CGPoint(x: s, y: p))
            }
            c.strokePath()
        }
    }
}
