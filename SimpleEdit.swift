import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// « Modifier le titre » / « Modifier l'album », comme dans Sonora :
/// Annuler · titre · Enregistrer, la pochette avec un rond appareil photo, puis des champs soulignés.
struct SimpleEditSheet: View {
    enum Target {
        case track(UUID)
        case album(String)
    }

    let target: Target
    var onAlbumRenamed: (String) -> Void = { _ in }

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var artist = ""
    @State private var number = ""
    @State private var loaded = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var working = false

    private var track: Track? {
        switch target {
        case .track(let id): library.track(id)
        case .album(let id): library.album(id)?.cover
        }
    }

    private var albumID: String? {
        if case .album(let id) = target { return id }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    artwork
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                        .padding(.bottom, 20)
                    field(albumID == nil ? "Titre" : "Titre de l’album", text: $title)
                    field("Artiste(s)", text: $artist)
                    if albumID == nil {
                        field("Numéro de piste", text: $number, keyboard: .numberPad)
                            .frame(width: 105)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(white: 0.11).ignoresSafeArea())
        .presentationBackground(Color(white: 0.11))
        .preferredColorScheme(.dark)
        .presentationCornerRadius(12)
        .onAppear(perform: load)
        .photosPicker(isPresented: $showPhotos, selection: $pickerItem, matching: .any(of: [.images, .videos]))
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .movie]) { result in
            if case .success(let url) = result { importFile(url) }
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack {
            Button("Annuler") { dismiss() }
            Spacer()
            Text(albumID == nil ? "Modifier le titre" : "Modifier l’album")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            Button("Enregistrer") { save() }
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .font(.system(size: 17))
        .foregroundStyle(.tint)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .padding(.top, 8)
    }

    // MARK: Pochette

    private var artwork: some View {
        ZStack {
            ArtworkView(track: track, animated: false, cornerRadius: 6, bordered: false)
                .frame(width: 150, height: 150)
                .overlay { Color.black.opacity(0.25).clipShape(RoundedRectangle(cornerRadius: 6)) }
            Menu {
                Button("Choisir dans Photos", systemImage: "photo.on.rectangle") { showPhotos = true }
                Button("Choisir dans Fichiers", systemImage: "folder") { showFiles = true }
                if hasMotion {
                    Button("Retirer la pochette animée", systemImage: "play.slash") { removeMotion() }
                }
                Divider()
                Button("Pochette d’origine", systemImage: "arrow.uturn.backward") { resetCover() }
            } label: {
                ZStack {
                    Circle().fill(Color(white: 0.55).opacity(0.85))
                    if working {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color(white: 0.3))
                    }
                }
                .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Changer la pochette")
        }
    }

    private var hasMotion: Bool {
        if let albumID, let a = library.album(albumID) { return library.motion(a.cover) != nil }
        if let t = track { return library.motion(t) != nil }
        return false
    }

    // MARK: Champs

    private func field(_ label: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 15))
                .foregroundStyle(SimpleStyle.secondary)
            TextField("", text: text)
                .font(.system(size: 17))
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .numberPad ? .never : .words)
                .autocorrectionDisabled()
                .padding(.horizontal, 5)
                .padding(.bottom, 10)
                .overlay(alignment: .bottom) { SimpleStyle.dyn(0.4, 0.75).frame(height: 1) }
        }
        .padding(.top, 14)
    }

    // MARK: Actions

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target {
        case .track(let id):
            guard let t = library.track(id) else { return }
            title = t.title
            artist = t.artist
            number = t.trackNumber > 0 ? "\(t.trackNumber)" : ""
        case .album(let id):
            guard let a = library.album(id) else { return }
            title = a.title
            artist = a.artist
        }
    }

    private func save() {
        switch target {
        case .track(let id):
            guard let t = library.track(id) else { break }
            library.updateInfo(id, title: title, artist: artist, album: t.album,
                               trackNumber: Int(number.filter(\.isNumber)) ?? 0,
                               year: t.year, lyrics: t.lyrics ?? "")
        case .album(let id):
            let newID = library.renameAlbum(id, title: title, artist: artist)
            if newID != id { onAlbumRenamed(newID) }
        }
        dismiss()
    }

    private var ids: Set<UUID> {
        switch target {
        case .track(let id): [id]
        case .album(let id): Set(library.album(id)?.tracks.map(\.id) ?? [])
        }
    }

    private func resetCover() {
        if let albumID {
            library.resetAlbumCover(albumID)
            library.resetAlbumMotion(albumID)
        } else {
            library.resetArtwork(ids)
            library.resetMotion(ids)
        }
    }

    private func removeMotion() {
        if let albumID { library.resetAlbumMotion(albumID) } else { library.resetMotion(ids) }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        working = true
        defer { working = false; pickerItem = nil }
        let types = item.supportedContentTypes
        if types.contains(where: { $0.conforms(to: .movie) }) {
            if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                if let albumID { library.setAlbumCover(albumID, file: movie.url, kind: .video) }
                else { library.setCustomArtwork(ids, file: movie.url, kind: .video) }
                try? FileManager.default.removeItem(at: movie.url)
            } else {
                library.message = "Impossible de charger cette vidéo"
            }
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            if types.contains(where: { $0.conforms(to: .gif) }) {
                if let albumID { library.setAlbumCover(albumID, data: data, ext: "gif", kind: .gif) }
                else { library.setCustomArtwork(ids, data: data, ext: "gif", kind: .gif) }
            } else if let image = UIImage(data: data) {
                if let albumID { library.setAlbumCover(albumID, image: image) }
                else { library.setCustomImage(ids, image: image) }
            } else {
                library.message = "Format d’image non reconnu"
            }
        } else {
            library.message = "Impossible de charger ce fichier"
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if type?.conforms(to: .gif) == true {
            if let albumID { library.setAlbumCover(albumID, file: url, kind: .gif) }
            else { library.setCustomArtwork(ids, file: url, kind: .gif) }
        } else if type?.conforms(to: .movie) == true {
            if let albumID { library.setAlbumCover(albumID, file: url, kind: .video) }
            else { library.setCustomArtwork(ids, file: url, kind: .video) }
        } else if let image = UIImage(contentsOfFile: url.path) {
            if let albumID { library.setAlbumCover(albumID, image: image) }
            else { library.setCustomImage(ids, image: image) }
        } else {
            library.message = "Format non reconnu"
        }
    }
}
