import SwiftUI
import SceneKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Nouvelle interface Platine : ciel nuageux, titres chromés, boîtiers de CD.

// MARK: Thème (fond, accent, titres chromés) — réglable dans les réglages.

struct PlatineBackdrop: Identifiable {
    let id: Int
    let name: String
    let top: Color
    let bottom: Color
    let text: Color
    let text2: Color
    let clouds: Bool
    /// Texte clair → apparence sombre (menus, champs, clavier).
    var scheme: ColorScheme { [0, 6, 7].contains(id) ? .dark : .light }
}

enum PlatineTheme {
    static let backdrops: [PlatineBackdrop] = [
        .init(id: 0, name: "Ciel nuageux", top: Color(hex: 0x3D8BE0), bottom: Color(hex: 0x8CC6F6), text: .white, text2: .white.opacity(0.8), clouds: true),
        .init(id: 1, name: "Ciel pâle", top: Color(hex: 0x9EC3D8), bottom: Color(hex: 0xEEF3F6), text: Color(hex: 0x1D2C36), text2: Color(hex: 0x4D6472), clouds: true),
        .init(id: 2, name: "Argent", top: Color(hex: 0xC9CED4), bottom: Color(hex: 0xF4F5F7), text: Color(hex: 0x1E2226), text2: Color(hex: 0x5A6168), clouds: false),
        .init(id: 3, name: "Rose", top: Color(hex: 0xE8B9C6), bottom: Color(hex: 0xFBEEF2), text: Color(hex: 0x3A1D27), text2: Color(hex: 0x7A5662), clouds: true),
        .init(id: 4, name: "Menthe", top: Color(hex: 0xA9D8C4), bottom: Color(hex: 0xEEF8F3), text: Color(hex: 0x15352A), text2: Color(hex: 0x4D6E61), clouds: true),
        .init(id: 5, name: "Sable", top: Color(hex: 0xE3CFAE), bottom: Color(hex: 0xFAF4EA), text: Color(hex: 0x3A2C17), text2: Color(hex: 0x77664D), clouds: false),
        .init(id: 6, name: "Nuit", top: Color(hex: 0x1B2533), bottom: Color(hex: 0x0B0F15), text: Color(hex: 0xEEF3F6), text2: Color(hex: 0x9FB0BB), clouds: false),
        // 7 : le thème d'un album (sa pochette, animée et floutée, en fond).
        .init(id: 7, name: "Pochette", top: Color(hex: 0x1A1A1F), bottom: Color(hex: 0x0B0B0E), text: .white, text2: .white.opacity(0.7), clouds: false),
    ]
    /// Les fonds proposés en pastilles (le thème d'album se choisit à part).
    static let swatchCount = 7
    static let albumBackdrop = 7
    static let albumAccent = 6
    static let albumKey = "platineAlbumTheme"
    static let albumColorKey = "platineAlbumColor"

    /// La couleur d'accent : une des 6 couleurs, ou celle de l'album choisi comme thème.
    static func accent(_ index: Int) -> Color {
        if index == albumAccent {
            let hex = UserDefaults.standard.integer(forKey: albumColorKey)
            return hex == 0 ? accents[0].1 : Color(hex: UInt32(hex))
        }
        return accents[min(max(index, 0), accents.count - 1)].1
    }

    /// Choisir un album comme thème de l'app (fond = sa pochette floue et animée, accent = sa couleur).
    @MainActor static func useAlbum(_ album: AlbumInfo, library: Library) {
        let c = library.dominantColor(for: album.cover) ?? Color(hex: 0xFA2D48)
        // Couleur assez claire pour se lire sur le fond sombre.
        let ui = UIColor(c.mix(.white, 0.25))
        var h: CGFloat = 0, sat: CGFloat = 0, br: CGFloat = 0, al: CGFloat = 0
        ui.getHue(&h, saturation: &sat, brightness: &br, alpha: &al)
        let fixed = UIColor(hue: h, saturation: max(sat, 0.45), brightness: max(br, 0.85), alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        fixed.getRed(&r, green: &g, blue: &b, alpha: &al)
        let hex = (Int(r * 255) << 16) | (Int(g * 255) << 8) | Int(b * 255)
        let d = UserDefaults.standard
        d.set(album.id, forKey: albumKey)
        d.set(max(hex, 1), forKey: albumColorKey)
        d.set(albumAccent, forKey: "platineAccent")
        d.set(albumBackdrop, forKey: "platineBackdrop")
    }
    static let accents: [(String, Color)] = [
        ("Rouge", Color(hex: 0xFA2D48)), ("Bleu", Color(hex: 0x0A84FF)), ("Rose", Color(hex: 0xFF4FA3)),
        ("Orange", Color(hex: 0xFF8A1F)), ("Vert", Color(hex: 0x28C76F)), ("Violet", Color(hex: 0x8E5CFF)),
    ]
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Lit le thème choisi dans les réglages.
struct PlatineStyle {
    @AppStorage("platineBackdrop") var backdropIndex = 0
    @AppStorage("platineAccent") var accentIndex = 0
    @AppStorage("platineChrome") var chrome = true
    var backdrop: PlatineBackdrop { PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)] }
    var accent: Color { PlatineTheme.accent(accentIndex) }
}

// MARK: Ciel et nuages

struct PlatineSky: View {
    var animateIn = false
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @State private var drift = false
    @State private var risen = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [b.top, b.top.mix(b.bottom, 0.3), b.bottom], startPoint: .top, endPoint: .bottom)
                if b.id == PlatineTheme.albumBackdrop {
                    PlatineAlbumSky()
                }
                if b.clouds {
                    ForEach(Array(Self.clouds.enumerated()), id: \.offset) { i, c in
                        Ellipse()
                            .fill(.white)
                            .frame(width: c.w * g.size.width, height: c.h * g.size.width)
                            .blur(radius: 16)
                            .opacity(0.85)
                            .position(x: c.x * g.size.width + (drift ? 22 : -10),
                                      y: c.y * g.size.height + (risen || !animateIn ? 0 : 260))
                            .animation(.easeInOut(duration: 22 + Double(i) * 3).repeatForever(autoreverses: true), value: drift)
                            .animation(.spring(response: 1.4, dampingFraction: 0.9).delay(Double(i) * 0.09), value: risen)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { drift = true; risen = true }
        .accessibilityHidden(true)
    }

    private struct Cloud { let x, y, w, h: CGFloat }
    private static let clouds: [Cloud] = [
        .init(x: 0.13, y: 0.82, w: 0.56, h: 0.23), .init(x: 0.79, y: 0.89, w: 0.66, h: 0.28),
        .init(x: 0.54, y: 0.97, w: 0.77, h: 0.31), .init(x: 0.85, y: 0.69, w: 0.41, h: 0.18),
        .init(x: 0.09, y: 0.60, w: 0.38, h: 0.15),
    ]
}

extension Color {
    func mix(_ other: Color, _ t: Double) -> Color {
        let a = UIColor(self), b = UIColor(other)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(t)
        return Color(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k)
    }
}

// MARK: Titres chromés

struct ChromeTitle: View {
    let text: String
    var size: CGFloat = 40
    @AppStorage("platineChrome") private var chrome = true
    @AppStorage("platineBackdrop") private var backdropIndex = 0

    var body: some View {
        let t = Text(text).font(.system(size: size, weight: .black)).tracking(-size * 0.025)
        if chrome {
            t.foregroundStyle(
                LinearGradient(stops: [
                    .init(color: .white, location: 0), .init(color: Color(hex: 0xEEF3F6), location: 0.38),
                    .init(color: Color(hex: 0xA9BAC5), location: 0.5), .init(color: Color(hex: 0xF4F8FA), location: 0.6),
                    .init(color: Color(hex: 0xD2DCE2), location: 0.82), .init(color: .white, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            )
            .shadow(color: Color(hex: 0x284658).opacity(0.55), radius: 0.4)
            .shadow(color: Color(hex: 0xAEBFCA), radius: 0, y: 1.5)
            .shadow(color: Color(hex: 0x9AADBA), radius: 0, y: 3)
            .shadow(color: .white.opacity(0.6), radius: 10)
            .shadow(color: Color(hex: 0x142838).opacity(0.25), radius: 8, y: 6)
        } else {
            t.foregroundStyle(PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)].text)
        }
    }
}

// MARK: CD et boîtier de CD

/// Un CD photo-réaliste : la pochette imprimée tourne, les reflets (bord argenté irisé, anneau miroir,
/// moyeu transparent) restent fixes comme sous une vraie lumière.
struct CDDisc: View {
    let track: Track?
    var spinning = false
    /// Vitesse de lecture (Slowed plus lent, Speed up / Nightcore plus rapide).
    var rate: Double = 1
    @State private var spin = DiscSpin()

    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            // Rotation pilotée image par image : régulière, à la vitesse de lecture, et figée en pause.
            TimelineView(.animation(paused: !spinning)) { ctx in
                let angle = spin.angle(at: ctx.date, running: spinning, rate: rate)
                ZStack {
                    ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
                        .frame(width: s, height: s)
                        .rotationEffect(.degrees(angle))
                        .mask(
                            ZStack {
                                Circle()
                                Circle().frame(width: s * 0.235, height: s * 0.235).blendMode(.destinationOut)
                            }
                            .compositingGroup()
                        )
                    Image("DiscOverlay").resizable().interpolation(.high)
                }
                .frame(width: s, height: s)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .compositingGroup()
        .shadow(color: Color(hex: 0x142838).opacity(0.35), radius: 10, y: 8)
        .accessibilityHidden(true)
    }
}

/// Garde l'angle du disque entre deux images (un tour en 1,8 s à vitesse normale, 33 tours/min).
final class DiscSpin {
    private var value = 0.0
    private var last: Date?

    func angle(at date: Date, running: Bool, rate: Double) -> Double {
        if running, let last {
            let dt = min(max(date.timeIntervalSince(last), 0), 0.1)
            value = (value + dt * 200 * rate).truncatingRemainder(dividingBy: 360)
        }
        last = running ? date : nil
        return value
    }
}

/// Un boîtier de CD photo-réaliste : la pochette sous le plastique, la charnière à nervures,
/// le film plastique d'emballage (plis, coins, soudure) et l'épaisseur du boîtier.
struct JewelCase: View {
    let track: Track?
    let title: String
    var tilt = true

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                Color.black
                ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
                    .frame(width: w * 0.915, height: w)
                    .offset(x: w * 0.085)
                Image("CaseOverlay").resizable().interpolation(.high)
            }
            .frame(width: w, height: w)
            .clipShape(RoundedRectangle(cornerRadius: w * 0.012))
            // l'épaisseur du boîtier, en plastique clair
            .background(
                RoundedRectangle(cornerRadius: w * 0.012)
                    .fill(LinearGradient(colors: [Color(white: 0.92).opacity(0.85), Color(white: 0.7).opacity(0.7)],
                                         startPoint: .top, endPoint: .bottom))
                    .offset(x: -w * 0.03, y: w * 0.025)
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .compositingGroup()
        .shadow(color: Color(hex: 0x142838).opacity(0.32), radius: 12, x: 2, y: 12)
        .rotation3DEffect(.degrees(tilt ? 9 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(tilt ? -13 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .accessibilityLabel(title)
    }
}

// MARK: Racine

struct PlatineRoot: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(Player.self) private var player
    /// L'animation de lancement se joue à chaque ouverture de l'app.
    @State private var showLaunch = true
    @AppStorage("platineReplayLaunch") private var replay = false
    @AppStorage("platineAccent") private var accentIndex = 0
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @State private var tab = 0
    @State private var showPlayer = false
    @State private var showSettings = false
    @Namespace private var zoom

    var body: some View {
        let accent = PlatineTheme.accent(accentIndex)
        ZStack {
            PlatineSky()
            tabs
            if showLaunch {
                PlatineLaunch { withAnimation(.easeInOut(duration: 0.5)) { showLaunch = false } }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.currentID == nil)
        .onChange(of: replay) { _, on in
            if on { replay = false; withAnimation(.easeInOut(duration: 0.3)) { showLaunch = true } }
        }
        // Comme Apple Music : le lecteur prend toute la page (on le baisse en glissant vers le bas).
        .fullScreenCover(isPresented: $showPlayer) {
            PlatinePlayer()
                .zoomTransition("platineNowPlaying", in: zoom)
        }
        .onChange(of: tab) { _, _ in
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .sheet(isPresented: $showSettings) { PlatineSettings() }
        .onAppear {
            // Platine : des CD toujours déballés, sans étiquette de prix.
            if settings.shrinkWrap { settings.shrinkWrap = false }
            if settings.priceStickers { settings.priceStickers = false }
        }
        .background { SimpleChorusHaptics() }
        .sensoryFeedback(.success, trigger: SimpleFeedback.shared.success)
        .tint(accent)
        .environment(\.colorScheme, PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)].scheme)
        .scrollIndicators(.hidden)
    }

    private var home: some View { NavigationStack { PlatineHome(showSettings: $showSettings, visible: tab == 0 && !showPlayer && !showLaunch) } }
    private var libraryTab: some View { NavigationStack { PlatineLibrary(showSettings: $showSettings) } }
    private var searchTab: some View { NavigationStack { PlatineSearch() } }

    @ViewBuilder private var tabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            nativeTabs
        } else {
            customTabs
        }
        #else
        customTabs
        #endif
    }

    #if compiler(>=6.2)
    /// La vraie barre d'onglets d'iOS 26 en Liquid Glass : on glisse le doigt d'un onglet à l'autre,
    /// la recherche à part, et le mini lecteur posé dessus comme dans Apple Music.
    @available(iOS 26.0, *)
    private var nativeTabs: some View {
        TabView(selection: $tab) {
            Tab("Accueil", systemImage: "house.fill", value: 0) { home }
            Tab("Bibliothèque", systemImage: "square.stack.fill", value: 1) { libraryTab }
            Tab("Recherche", systemImage: "magnifyingglass", value: 2, role: .search) { searchTab }
        }
        .tabViewBottomAccessory {
            PlatineAccessory(zoom: zoom) { if player.currentID != nil { showPlayer = true } }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay(alignment: .bottom) { SimpleToastBar().padding(.bottom, 130).padding(.horizontal, 10) }
        .sensoryFeedback(.selection, trigger: tab)
    }
    #endif

    private var customTabs: some View {
        ZStack {
            home.opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
            libraryTab.opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
            searchTab.opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                SimpleToastBar()
                if player.currentID != nil {
                    PlatineMiniPlayer(zoom: zoom) { showPlayer = true }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                PlatineTabBar(tab: $tab)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
    }
}

// MARK: Barre d'onglets et mini lecteur (verre sombre)

struct PlatineTabBar: View {
    @Binding var tab: Int
    @AppStorage("platineAccent") private var accentIndex = 0

    var body: some View {
        let accent = PlatineTheme.accent(accentIndex)
        HStack(spacing: 0) {
            item(0, "Accueil", "house.fill")
            item(1, "Bibliothèque", "square.stack.fill")
            item(2, "Recherche", "magnifyingglass")
        }
        .padding(5)
        .frame(height: 64)
        .platineGlass(Capsule())
        .environment(\.colorScheme, .dark)
        .tint(accent)
        .sensoryFeedback(.selection, trigger: tab)
    }

    private func item(_ i: Int, _ title: String, _ icon: String) -> some View {
        let accent = PlatineTheme.accent(accentIndex)
        return Button { if tab != i { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = i } } } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tab == i ? accent : .white.opacity(0.85))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if tab == i { Capsule().fill(.white.opacity(0.14)) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == i ? .isSelected : [])
    }
}

struct PlatineMiniPlayer: View {
    var zoom: Namespace.ID
    var open: () -> Void
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var tapped = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        HStack(spacing: 12) {
            CDDisc(track: t, spinning: player.isPlaying, rate: player.effect.rate)
                .frame(width: 46, height: 46)
                .zoomSource("platineNowPlaying", in: zoom)
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.title ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(t?.displayArtist ?? "").font(.system(size: 13)).opacity(0.6).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { tapped += 1; player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20)).frame(width: 34, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            Button { tapped += 1; player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 18)).frame(width: 34, height: 44)
            }
            .accessibilityLabel("Suivant")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: 62)
        .platineGlass(Capsule())
        .environment(\.colorScheme, .dark)
        .contentShape(Capsule())
        .onTapGesture(perform: open)
        .sensoryFeedback(.impact(weight: .light), trigger: tapped)
    }
}

// MARK: En-tête commun : titre chromé, icône de l'app + appareil de sortie, bouton

struct PlatineHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ChromeTitle(text: title, size: 40)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 6)
            trailing()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

/// L'icône de l'app et l'appareil où sort le son (iPhone, AirPods…), avec une mini animation.
struct PlatineDeviceBadge: View {
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @State private var device = PlatineDeviceBadge.currentDevice()
    @State private var bob = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        HStack(spacing: 6) {
            Image("Preview-Platine")
                .resizable()
                .scaledToFill()
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                .rotationEffect(.degrees(bob ? -4 : 0))
                .offset(y: bob ? -1.5 : 0)
                .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: bob)
            Image(systemName: device.icon).font(.system(size: 11, weight: .semibold))
            Text(device.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(b.text)
        .padding(.leading, 3)
        .padding(.trailing, 10)
        .frame(height: 30)
        .background(.white.opacity(0.26), in: Capsule())
        .onAppear { bob = true }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            withAnimation { device = Self.currentDevice() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sortie audio : \(device.name)")
    }

    static func currentDevice() -> (name: String, icon: String) {
        guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            return (UIDevice.current.model, "iphone")
        }
        switch out.portType {
        case .builtInSpeaker, .builtInReceiver:
            return (Self.modelName(), "iphone")
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            let n = out.portName.lowercased()
            let icon = n.contains("max") ? "airpodsmax" : (n.contains("pro") ? "airpodspro" : (n.contains("airpods") ? "airpods" : "headphones"))
            return (out.portName, icon)
        case .headphones: return (out.portName, "headphones")
        case .airPlay: return (out.portName, "airplayaudio")
        case .carAudio: return (out.portName, "car.fill")
        default: return (out.portName, "speaker.wave.2.fill")
        }
    }

    /// « iPhone 13 », etc. à partir de l'identifiant de l'appareil.
    static func modelName() -> String {
        var info = utsname()
        uname(&info)
        let id = withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
        let map: [String: String] = [
            "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8", "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
            "iPhone14,5": "iPhone 13", "iPhone14,4": "iPhone 13 mini", "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
        ]
        return map[id] ?? "iPhone"
    }
}

struct PlatineCircleButton: View {
    let icon: String
    var label: String
    var action: () -> Void
    @AppStorage("platineBackdrop") private var backdropIndex = 0

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)].text)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.26), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: Accueil : carrousel de boîtiers, le CD sort quand on touche

struct PlatineHome: View {
    @Binding var showSettings: Bool
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var index = 0
    @State private var out: String?
    @State private var openAlbum: String?
    @State private var motion = MotionTilt()
    @State private var onScreen = false
    var visible = true
    private var active: Bool { visible && onScreen && openAlbum == nil }
    @State private var bump = 0
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0

    private var recent: [AlbumInfo] {
        let all = library.albums
        let sorted = all.sorted { a, b in
            let la = a.tracks.compactMap(\.lastPlayed).max() ?? a.latestAdd
            let lb = b.tracks.compactMap(\.lastPlayed).max() ?? b.latestAdd
            return la > lb
        }
        return Array(sorted.prefix(12))
    }

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let accent = PlatineTheme.accent(accentIndex)
        let albums = recent
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PlatineHeader(title: "Accueil") {
                    PlatineCircleButton(icon: "gearshape.fill", label: "Réglages") { showSettings = true }
                }
                Text("Écoutés récemment")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(b.text)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                if albums.isEmpty {
                    SimpleEmpty(icon: "opticaldisc", title: "Aucun CD pour l’instant",
                                text: "Importe ta musique depuis la Bibliothèque.")
                        .foregroundStyle(b.text)
                } else {
                    carousel(albums)
                        .frame(height: 400)
                    let a = albums[min(index, albums.count - 1)]
                    VStack(spacing: 2) {
                        Text(a.title).font(.system(size: 24, weight: .bold)).lineLimit(1)
                        Text("\(a.artist)\(a.year > 0 ? " · \(a.year)" : "")").font(.system(size: 14)).foregroundStyle(b.text2)
                    }
                    .foregroundStyle(b.text)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .animation(nil, value: index)
                    HStack(spacing: 6) {
                        ForEach(albums.indices, id: \.self) { i in
                            Capsule().fill(i == index ? accent : b.text.opacity(0.25))
                                .frame(width: i == index ? 18 : 6, height: 6)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .animation(.spring(response: 0.3), value: index)
                }
            }
            .padding(.bottom, 30)
        }
        .background { PlatineSky() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openAlbum) { PlatineAlbumView(albumID: $0) }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .onChange(of: active) { _, on in if on { motion.start() } else { motion.stop() } }
        .sensoryFeedback(.impact(weight: .medium), trigger: bump)
    }

    private func carousel(_ albums: [AlbumInfo]) -> some View {
        // Les vrais boîtiers de CD en 3D (ceux de l'ancienne Collection) : glisse pour faire défiler,
        // 1er appui = le CD sort (petite vibration), 2e appui = l'album s'ouvre, appui long = le dos du boîtier.
        ShelfSceneView(albums: albums, startIndex: min(index, max(0, albums.count - 1)), motion: motion,
                       paused: !active,
                       onFocus: { i in
                           if index != i { index = i }
                           if out != nil { out = nil; ShelfSceneController.shared?.putAllDiscsBack() }
                       },
                       onOpen: { i in
                           guard let a = albums[safe: i] else { return }
                           if out == a.id {
                               openAlbum = a.id
                           } else {
                               ShelfSceneController.shared?.putAllDiscsBack()
                               ShelfSceneController.shared?.setDiscOut(true, at: i)
                               out = a.id
                               bump += 1
                           }
                       },
                       onLongPress: { _ in ShelfSceneController.shared?.toggleFlip() },
                       onDiscTap: { i in
                           // Toucher le CD le range dans son boîtier.
                           ShelfSceneController.shared?.setDiscOut(false, at: i)
                           out = nil
                           bump += 1
                       })
            .onAppear { ShelfSceneController.shared?.useCompactFraming() }
    }

}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: Bibliothèque : grille de boîtiers

struct PlatineLibrary: View {
    @Binding var showSettings: Bool
    @Environment(Library.self) private var library
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @State private var pickFiles = false
    @State private var picked: [URL] = []
    @State private var importMode: SimpleImportMode?
    @State private var reviewing = false
    @State private var showWifi = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let albums = library.albums
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PlatineHeader(title: "Albums") {
                    Menu {
                        Button("Nouvel album", systemImage: "rectangle.stack.badge.plus") { startImport(.album) }
                        Button("Importer des titres", systemImage: "music.note") { startImport(.loose) }
                        Button("Depuis l’ordinateur (Wi‑Fi)", systemImage: "wifi") { showWifi = true }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(b.text)
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.26), in: Circle())
                    }
                    .accessibilityLabel("Ajouter de la musique")
                }
                if albums.isEmpty {
                    SimpleEmpty(icon: "square.stack", title: "Aucun album",
                                text: "Ajoute ta musique depuis Fichiers ou en Wi‑Fi depuis ton ordinateur.",
                                actionTitle: "Importer des titres", action: { startImport(.album) })
                        .foregroundStyle(b.text)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22)], spacing: 26) {
                        ForEach(albums) { a in
                            NavigationLink(value: a.id) {
                                VStack(alignment: .leading, spacing: 2) {
                                    CaseSnapshotView(album: a)
                                        .padding(.bottom, 10)
                                    Text(a.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                    Text(a.artist).font(.system(size: 13)).foregroundStyle(b.text2).lineLimit(1)
                                }
                                .foregroundStyle(b.text)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .background { PlatineSky() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: String.self) { PlatineAlbumView(albumID: $0) }
        .navigationDestination(isPresented: $showWifi) { WifiTransferView().scrollContentBackground(.hidden).platineThemed() }
        .fileImporter(isPresented: $pickFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                picked = urls
                reviewing = true
            }
        }
        .sheet(isPresented: $reviewing) { SimpleImportReview(urls: picked, mode: importMode ?? .loose).platineThemed() }
    }

    private func startImport(_ mode: SimpleImportMode) {
        importMode = mode
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            pickFiles = true
        }
    }
}

// MARK: Recherche (dans ta musique)

struct PlatineSearch: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let albums = q.isEmpty ? [] : library.albums.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
        let tracks = q.isEmpty ? [] : library.tracks.filter { $0.title.lowercased().contains(q) || $0.displayArtist.lowercased().contains(q) }.prefix(40)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PlatineHeader(title: "Recherche") { EmptyView() }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    TextField("Albums, titres, artistes", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Effacer")
                    }
                }
                .foregroundStyle(b.text)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 20)
                .padding(.top, 14)
                if !q.isEmpty && albums.isEmpty && tracks.isEmpty {
                    SimpleEmpty(icon: "magnifyingglass", title: "Aucun résultat pour « \(query) »",
                                text: "Vérifie l’orthographe ou essaie avec le nom de l’artiste.")
                        .foregroundStyle(b.text)
                }
                if !albums.isEmpty {
                    Text("Albums").font(.system(size: 20, weight: .bold)).foregroundStyle(b.text)
                        .padding(.horizontal, 20).padding(.top, 22)
                    ScrollView(.horizontal) {
                        HStack(spacing: 18) {
                            ForEach(albums) { a in
                                NavigationLink(value: a.id) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        JewelCase(track: a.cover, title: a.title).frame(width: 130).padding(.bottom, 8)
                                        Text(a.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                        Text(a.artist).font(.system(size: 12)).foregroundStyle(b.text2).lineLimit(1)
                                    }
                                    .frame(width: 130)
                                    .foregroundStyle(b.text)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    }
                    .scrollIndicators(.hidden)
                }
                if !tracks.isEmpty {
                    Text("Titres").font(.system(size: 20, weight: .bold)).foregroundStyle(b.text)
                        .padding(.horizontal, 20).padding(.top, 22)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks)) { t in
                            PlatineTrackRow(track: t, number: nil, queue: tracks.map(\.id), source: "Recherche")
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.immediately)
        .background { PlatineSky() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: String.self) { PlatineAlbumView(albumID: $0) }
    }
}

// MARK: Ligne de titre

struct PlatineTrackRow: View {
    let track: Track
    let number: Int?
    let queue: [UUID]
    var source: String
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0
    @State private var editing = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let accent = PlatineTheme.accent(accentIndex)
        let current = player.currentID == track.id
        HStack(spacing: 14) {
            if let number {
                Group {
                    if current {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    } else {
                        Text("\(number)")
                    }
                }
                .font(.system(size: 14))
                .foregroundStyle(current ? accent : b.text2)
                .frame(width: 22)
            } else {
                ArtworkView(track: track, animated: false, small: true, cornerRadius: 4, bordered: false)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 16)).foregroundStyle(current ? accent : b.text).lineLimit(1)
                if number == nil {
                    Text(track.displayArtist).font(.system(size: 13)).foregroundStyle(b.text2).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(formatTime(track.duration)).font(.system(size: 14)).monospacedDigit().foregroundStyle(b.text2)
            Menu {
                Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    player.playNext([track.id])
                    SimpleFeedback.shared.success += 1
                    SimpleFeedback.shared.show("« \(track.title) » sera lu ensuite", icon: "text.line.first.and.arrowtriangle.forward")
                }
                Divider()
                Button("Modifier les infos du titre", systemImage: "pencil") { editing = true }
                Button("Supprimer de la bibliothèque", systemImage: "trash", role: .destructive) {
                    SimpleFeedback.shared.remove([track.id], label: "« \(track.title) » supprimé", library: library)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(b.text)
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { b.text.opacity(0.15).frame(height: 0.5).padding(.leading, 20) }
        .contentShape(Rectangle())
        .onTapGesture { SimpleSource.set(source); player.play(ids: queue, startAt: track.id) }
        .sheet(isPresented: $editing) { SimpleEditSheet(target: .track(track.id)) }
        .opacity(SimpleFeedback.shared.isHidden(track.id) ? 0 : 1)
        .frame(height: SimpleFeedback.shared.isHidden(track.id) ? 0 : nil)
        .clipped()
        .animation(.easeInOut(duration: 0.25), value: SimpleFeedback.shared.isHidden(track.id))
    }
}

// MARK: Page album

struct PlatineAlbumView: View {
    let albumID: String
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0
    @State private var editing = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let accent = PlatineTheme.accent(accentIndex)
        ZStack(alignment: .topLeading) {
            if let a = library.album(albumID) {
                let moving = settings.animatedArtwork && library.motion(a.cover) != nil
                ScrollView {
                    VStack(spacing: 0) {
                        if moving {
                            // Comme Apple Music : la pochette animée occupe toute la largeur, jusqu'en haut
                            // de l'écran, et se fond dans le fond.
                            let w = UIScreen.main.bounds.width
                            ArtworkView(track: a.cover, animated: true, cornerRadius: 0, bordered: false)
                                .frame(width: w, height: w)
                                .clipped()
                                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                                             .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                                .padding(.bottom, -70)
                        } else {
                            ArtworkView(track: a.cover, animated: false, cornerRadius: 6, bordered: false)
                                .frame(width: 250, height: 250)
                                .shadow(color: Color(hex: 0x142838).opacity(0.35), radius: 24, y: 16)
                                .padding(.top, 64)
                        }
                        ChromeTitle(text: a.title, size: 34)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 20)
                            .padding(.top, 22)
                        Text(a.artist).font(.system(size: 19)).foregroundStyle(accent).padding(.top, 6)
                        Text([AlbumGenres.genre(a.id) ?? "", a.year > 0 ? "\(a.year)" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(b.text2).padding(.top, 4)
                        HStack(spacing: 12) {
                            glassButton("Lecture", "play.fill") { SimpleSource.set(a.title); player.play(ids: a.tracks.map(\.id), shuffled: false) }
                            glassButton("Aléatoire", "shuffle") { SimpleSource.set(a.title); player.play(ids: a.tracks.map(\.id), shuffled: true) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                                PlatineTrackRow(track: t, number: i + 1, queue: a.tracks.map(\.id), source: a.title)
                            }
                        }
                        Text("\(songCount(a.tracks.count)), \(formatDuration(a.duration))")
                            .font(.system(size: 13)).foregroundStyle(b.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.top, 14)
                    }
                    .padding(.bottom, 30)
                }
                .ignoresSafeArea(edges: moving ? .top : [])
            } else {
                SimpleEmpty(icon: "square.stack", title: "Album introuvable", text: "").foregroundStyle(b.text)
            }
            HStack {
                PlatineCircleButton(icon: "chevron.left", label: "Retour") { dismiss() }
                Spacer()
                if library.album(albumID) != nil {
                    Menu {
                        Button("Modifier l’album", systemImage: "pencil") { editing = true }
                        if let a = library.album(albumID) {
                            Button("Utiliser comme thème", systemImage: "paintpalette") {
                                withAnimation(.easeInOut(duration: 0.5)) { PlatineTheme.useAlbum(a, library: library) }
                                SimpleFeedback.shared.show("Thème « \(a.title) » appliqué")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(b.text)
                            .frame(width: 38, height: 38)
                            .background(.white.opacity(0.26), in: Circle())
                    }
                    .accessibilityLabel("Options de l’album")
                }
            }
            .padding(.horizontal, 16)
        }
        .background { PlatineSky() }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $editing) {
            SimpleEditSheet(target: .album(albumID), onAlbumRenamed: { _ in dismiss() })
        }
        .environment(\.colorScheme, b.scheme)
    }

    private func glassButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(b.text)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Lecteur : pochette carrée, paroles, vitesse

struct PlatinePlayer: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var volume = VolumeModel()
    @State private var editing = false
    @State private var pull: CGFloat = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        let base = t.flatMap { library.dominantColor(for: $0) } ?? Color(hex: 0x3D8BE0)
        // Pochette animée : comme Apple Music, elle prend tout le haut de l'écran et se fond dans le fond.
        let moving = t.flatMap { settings.animatedArtwork ? library.motion($0) : nil } != nil
        let fullBleed = moving && !showLyrics && !showQueue
        GeometryReader { g in
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    Capsule().fill(.white.opacity(0.4)).frame(width: 36, height: 5)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .contentShape(Rectangle())
                        .onTapGesture { dismiss() }
                    if showLyrics, let t {
                        compactHeader(t).padding(.top, 6)
                        SimpleLyrics(track: t)
                            .transition(.opacity)
                    } else if showQueue {
                        compactHeader(t).padding(.top, 6)
                        PlatineQueue()
                            .transition(.opacity)
                    } else if fullBleed {
                        Spacer(minLength: 0)
                        titleRow(t)
                    } else {
                        Spacer(minLength: 8)
                        // Grande pochette arrondie, qui rapetisse en pause.
                        ArtworkView(track: t, animated: false, cornerRadius: 12, bordered: false)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: .black.opacity(player.isPlaying ? 0.4 : 0.2), radius: player.isPlaying ? 28 : 12, y: player.isPlaying ? 18 : 6)
                            .scaleEffect(player.isPlaying ? 1 : 0.8)
                            .animation(.spring(response: 0.55, dampingFraction: 0.68), value: player.isPlaying)
                            .padding(.horizontal, 30)
                            .transition(.opacity)
                        Spacer(minLength: 8)
                        titleRow(t)
                    }
                    PlatineScrubber().padding(.horizontal, 30).padding(.top, 18)
                    controls.padding(.top, 12)
                    PlatineVolume(model: volume).padding(.horizontal, 30).padding(.top, 20)
                    bottomRow.padding(.top, 16).padding(.bottom, max(8, g.safeAreaInsets.bottom > 0 ? 4 : 12))
                }
                .padding(.top, g.safeAreaInsets.top > 0 ? 0 : 10)
            }
        }
        .foregroundStyle(.white)
        .background(alignment: .topLeading) {
            HiddenVolumeView(model: volume)
                .frame(width: 1, height: 1)
                .clipped()
                .opacity(0.001)
                .offset(x: -50, y: -50)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                PlatineArtBackground(track: t, tint: base)
                if moving {
                    let w = UIScreen.main.bounds.width
                    ArtworkView(track: t, animated: true, cornerRadius: 0, bordered: false)
                        .frame(width: w, height: w * 1.25)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.6),
                                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                        .opacity(fullBleed ? 1 : 0)
                        .animation(.easeInOut(duration: 0.45), value: fullBleed)
                        .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea()
        }
        .offset(y: pull)
        .simultaneousGesture(
            // Glisser vers le bas pour baisser le lecteur (iOS 17 ; dès iOS 18 le zoom s'en charge aussi).
            DragGesture(minimumDistance: 20)
                .onChanged { v in if v.translation.height > 0, abs(v.translation.height) > abs(v.translation.width), v.startLocation.y < 260 { pull = v.translation.height } }
                .onEnded { v in
                    if pull > 130 || v.predictedEndTranslation.height > 400 && pull > 40 { dismiss() }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { pull = 0 }
                }
        )
        .environment(\.colorScheme, .dark)
        .statusBarHidden(false)
        .sheet(isPresented: $editing) { if let t { SimpleEditSheet(target: .track(t.id)) } }
        .onChange(of: player.currentID) { _, id in if id == nil { dismiss() } }
    }

    private func titleRow(_ t: Track?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.title ?? "").font(.system(size: 21, weight: .semibold)).lineLimit(1)
                Text(t?.displayArtist ?? "").font(.system(size: 19)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(t?.id)
            .transition(.opacity)
            moreMenu(t)
        }
        .padding(.horizontal, 30)
        .animation(.easeInOut(duration: 0.25), value: t?.id)
    }

    private func compactHeader(_ t: Track?) -> some View {
        HStack(spacing: 12) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: 6, bordered: false)
                .frame(width: 58, height: 58)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(t?.title ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(t?.displayArtist ?? "").font(.system(size: 15)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            moreMenu(t)
        }
        .padding(.horizontal, 24)
    }

    private func moreMenu(_ t: Track?) -> some View {
        Menu {
            Button(player.shuffle ? "Désactiver l’aléatoire" : "Aléatoire", systemImage: "shuffle") { player.setShuffle(!player.shuffle) }
            Button(player.repeatMode == .off ? "Répéter" : (player.repeatMode == .one ? "Ne plus répéter" : "Répéter le titre"),
                   systemImage: player.repeatMode == .one ? "repeat.1" : "repeat") { player.cycleRepeat() }
            Divider()
            Button("Modifier", systemImage: "pencil") { editing = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .bold))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.16), in: Circle())
        }
        .accessibilityLabel("Plus d’options")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Spacer()
            PlatineTransportButton(icon: "backward.fill", size: 32, label: "Précédent") { player.previous() }
            Spacer()
            PlatineTransportButton(icon: player.isPlaying ? "pause.fill" : "play.fill", size: 46,
                                   label: player.isPlaying ? "Pause" : "Lecture") { player.togglePlay() }
            Spacer()
            PlatineTransportButton(icon: "forward.fill", size: 32, label: "Suivant") { player.next() }
            Spacer()
        }
        .frame(height: 70)
    }

    private var bottomRow: some View {
        HStack(spacing: 0) {
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle(); if showLyrics { showQueue = false } }
            } label: { bottomIcon("quote.bubble", on: showLyrics) }
            .accessibilityLabel("Paroles")
            Spacer()
            PlatineSpeedMenu()
            Spacer()
            RoutePicker(tint: UIColor(white: 1, alpha: 0.6)).frame(width: 26, height: 26).frame(width: 44, height: 44)
                .accessibilityLabel("AirPlay")
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { showQueue.toggle(); if showQueue { showLyrics = false } }
            } label: { bottomIcon("list.bullet", on: showQueue) }
            .accessibilityLabel("À suivre")
            Spacer()
        }
        .buttonStyle(.plain)
    }

    private func bottomIcon(_ name: String, on: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(on ? Color.black.opacity(0.75) : Color.white.opacity(0.6))
            .frame(width: 36, height: 36)
            .background(on ? Color.white.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .frame(width: 44, height: 44)
    }
}

/// Bouton du lecteur comme Apple Music : grand symbole, un rond clair apparaît sous le doigt.
struct PlatineTransportButton: View {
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
            .frame(width: 80, height: 70)
            .background(Circle().fill(.white.opacity(pressed ? 0.16 : 0)).frame(width: 74, height: 74))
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

/// La barre fine d'Apple Music : pas de rond, elle s'épaissit quand on la tient.
struct PlatineBar: View {
    var value: Double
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
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white.opacity(active ? 0.95 : 0.72)).frame(width: w * v)
            }
            .frame(height: active ? 12 : 7)
            .clipShape(Capsule())
            .scaleEffect(x: active ? 1.03 : 1, y: 1)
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

struct PlatineScrubber: View {
    @Environment(Player.self) private var player
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || dragValue != nil)) { _ in
            let dur = max(player.duration, 1)
            let value = dragValue ?? min(player.liveTime, dur)
            VStack(spacing: 6) {
                PlatineBar(value: value / dur,
                           onChange: { dragValue = $0 * dur },
                           onEnd: { player.seek(to: $0 * dur); dragValue = nil })
                    .frame(height: 22)
                HStack {
                    Text(formatTime(value))
                    Spacer()
                    Text("-" + formatTime(max(0, dur - value)))
                }
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(dragValue == nil ? 0.5 : 0.85))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Position")
    }
}

struct PlatineVolume: View {
    let model: VolumeModel

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill").font(.system(size: 13))
            PlatineBar(value: Double(model.volume),
                       onChange: { v in model.holding = true; model.set(Float(v)) },
                       onEnd: { _ in model.release() })
                .frame(height: 26)
                .animation(model.holding ? nil : .easeOut(duration: 0.25), value: model.volume)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
        }
        .foregroundStyle(.white.opacity(0.55))
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(model.volume * 100)) %")
    }
}

/// Vitesse de lecture (Slowed, Normal, Speed up, Nightcore), en blanc pour le lecteur.
struct PlatineSpeedMenu: View {
    @Environment(Player.self) private var player

    var body: some View {
        let current = SoundEffect.speedGroup.contains(player.effect) ? player.effect : .original
        let choices: [(String, SoundEffect, String)] = [("Slowed", .slowed, "tortoise"), ("Normal", .original, "circle"),
                                                        ("Speed up", .spedUp, "hare"), ("Nightcore", .nightcore, "bolt")]
        Menu {
            Picker("Vitesse", selection: Binding(get: { current }, set: { player.setEffect($0) })) {
                ForEach(choices, id: \.0) { c in Label(c.0, systemImage: c.2).tag(c.1) }
            }
        } label: {
            Image(systemName: current == .original ? "gauge.with.dots.needle.50percent"
                  : current == .slowed ? "gauge.with.dots.needle.0percent" : "gauge.with.dots.needle.100percent")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(current == .original ? Color.white.opacity(0.6) : Color.black.opacity(0.75))
                .frame(width: 36, height: 36)
                .background(current == .original ? .clear : Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(width: 44, height: 44)
        }
        .sensoryFeedback(.selection, trigger: player.effect)
        .accessibilityLabel("Vitesse")
    }
}

// MARK: Réglages

struct PlatineSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library
    @AppStorage(PlatineTheme.albumKey) private var albumTheme = ""
    @Environment(AppSettings.self) private var settings
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0
    @AppStorage("platineChrome") private var chrome = true
    @AppStorage("simpleChorusHaptic") private var chorusHaptic = true
    @AppStorage("platineReplayLaunch") private var replay = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        let accent = PlatineTheme.accent(accentIndex)
        ZStack {
            PlatineSky()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        ChromeTitle(text: "Réglages", size: 38)
                        Spacer()
                        PlatineCircleButton(icon: "xmark", label: "Fermer") { dismiss() }
                    }
                    .padding(.top, 20)
                    card("Fond") {
                        swatches(PlatineTheme.backdrops.prefix(PlatineTheme.swatchCount).map { ($0.name, AnyShapeStyle(LinearGradient(colors: [$0.top, $0.bottom], startPoint: .top, endPoint: .bottom))) },
                                 selected: $backdropIndex)
                    }
                    card("Thème d’un album") {
                        albumThemes
                    }
                    card("Couleur d’accent") {
                        swatches(PlatineTheme.accents.map { ($0.0, AnyShapeStyle($0.1)) }, selected: $accentIndex)
                    }
                    card(nil) {
                        VStack(spacing: 12) {
                            Toggle("Titres chromés", isOn: $chrome)
                            Toggle("Pochettes animées", isOn: Bindable(settings).animatedArtwork)
                            Toggle("Vibrer au refrain", isOn: $chorusHaptic)
                        }
                        .tint(accent)
                    }
                    card(nil) {
                        Button("Revoir l’animation de lancement") { dismiss(); replay = true }
                            .foregroundStyle(accent)
                    }
                }
                .foregroundStyle(b.text)
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .environment(\.colorScheme, b.scheme)
        .sensoryFeedback(.selection, trigger: backdropIndex)
        .sensoryFeedback(.selection, trigger: accentIndex)
    }

    /// Les pochettes : en toucher une donne son thème à toute l'app (fond animé flou + couleur).
    private var albumThemes: some View {
        let accent = PlatineTheme.accent(accentIndex)
        return ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(library.albums) { a in
                    let on = backdropIndex == PlatineTheme.albumBackdrop && albumTheme == a.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.5)) { PlatineTheme.useAlbum(a, library: library) }
                    } label: {
                        VStack(spacing: 5) {
                            ArtworkView(track: a.cover, animated: false, small: true, cornerRadius: 8, bordered: false)
                                .frame(width: 64, height: 64)
                                .padding(3)
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? accent : .clear, lineWidth: 2.5))
                            Text(a.title).font(.system(size: 11)).lineLimit(1).frame(width: 70)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Thème \(a.title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func card<C: View>(_ title: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).opacity(0.75) }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
    }

    private func swatches(_ items: [(String, AnyShapeStyle)], selected: Binding<Int>) -> some View {
        let accent = PlatineTheme.accent(accentIndex)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 10)], spacing: 12) {
            ForEach(items.indices, id: \.self) { i in
                Button { withAnimation(.easeInOut(duration: 0.4)) { selected.wrappedValue = i } } label: {
                    VStack(spacing: 5) {
                        Circle().fill(items[i].1)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(.black.opacity(0.1)))
                            .padding(3)
                            .overlay(Circle().stroke(selected.wrappedValue == i ? accent : .clear, lineWidth: 2.5))
                        Text(items[i].0).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[i].0)
                .accessibilityAddTraits(selected.wrappedValue == i ? .isSelected : [])
            }
        }
    }
}

// MARK: Animation de lancement : ciel, nuages, objets musique qui arrivent des bords

struct PlatineLaunch: View {
    var done: () -> Void
    @Environment(Library.self) private var library
    @State private var go = false
    @State private var floatUp = false
    @State private var pop = 0
    @State private var finished = false

    private func finish() {
        guard !finished else { return }
        finished = true
        done()
    }

    private struct Obj: Identifiable {
        let id: Int
        let x, y, size, rot, fromX, fromY: CGFloat
    }
    // Positions en fraction de l'écran (largeur pour x et la taille, hauteur pour y).
    private let objs: [Obj] = [
        .init(id: 0, x: 0.16, y: 0.16, size: 0.24, rot: -14, fromX: -260, fromY: -200),
        .init(id: 1, x: 0.82, y: 0.17, size: 0.27, rot: 12, fromX: 260, fromY: -220),
        .init(id: 2, x: 0.48, y: 0.10, size: 0.15, rot: 8, fromX: 0, fromY: -260),
        .init(id: 3, x: 0.08, y: 0.48, size: 0.30, rot: -6, fromX: -300, fromY: 0),
        .init(id: 4, x: 0.87, y: 0.45, size: 0.19, rot: -10, fromX: 300, fromY: 40),
        .init(id: 5, x: 0.14, y: 0.70, size: 0.15, rot: -12, fromX: -260, fromY: 200),
        .init(id: 6, x: 0.83, y: 0.74, size: 0.22, rot: 14, fromX: 280, fromY: 240),
        .init(id: 7, x: 0.42, y: 0.76, size: 0.25, rot: 6, fromX: 0, fromY: 300),
    ]

    var body: some View {
        let albums = library.albums
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                PlatineSky(animateIn: true)
                ForEach(objs) { o in
                    object(o.id, albums: albums)
                        .frame(width: o.size * w, height: o.size * w)
                        .rotationEffect(.degrees(floatUp ? o.rot + 3 : o.rot))
                        .offset(y: floatUp ? -8 : 0)
                        .animation(.easeInOut(duration: 4.2 + Double(o.id % 3)).repeatForever(autoreverses: true).delay(Double(o.id) * 0.2), value: floatUp)
                        .position(x: o.x * w, y: o.y * h)
                        .offset(x: go ? 0 : o.fromX, y: go ? 0 : o.fromY)
                        .rotationEffect(.degrees(go ? 0 : o.rot * 3))
                        .scaleEffect(go ? 1 : 0.6)
                        .opacity(go ? 1 : 0)
                        .animation(.spring(response: 0.9, dampingFraction: 0.68).delay(0.5 + Double(o.id) * 0.08), value: go)
                }
                VStack(spacing: 0) {
                    Image("Preview-Platine")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 74, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.18)).padding(-6))
                        .shadow(color: Color(hex: 0x001E46).opacity(0.3), radius: 15, y: 10)
                        .scaleEffect(go ? 1 : 0.01)
                        .animation(.spring(response: 0.6, dampingFraction: 0.5).delay(1.1), value: go)
                    ChromeTitle(text: "PLATINE", size: 52)
                        .padding(.top, 22)
                        .opacity(go ? 1 : 0)
                        .offset(y: go ? 0 : 14)
                        .animation(.easeOut(duration: 0.7).delay(1.35), value: go)
                    Text("Toute ta musique, tes CD,\nrien qu’à toi.")
                        .font(.system(size: 17, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .shadow(color: Color(hex: 0x00285A).opacity(0.25), radius: 8)
                        .padding(.top, 12)
                        .opacity(go ? 1 : 0)
                        .offset(y: go ? 0 : 14)
                        .animation(.easeOut(duration: 0.7).delay(1.5), value: go)
                }
                .position(x: w / 2, y: h * 0.42)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .onAppear {
            go = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { floatUp = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { pop += 1 }
            // Puis l'app s'ouvre toute seule (un appui passe l'animation).
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { finish() }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: pop)
    }

    @ViewBuilder private func object(_ id: Int, albums: [AlbumInfo]) -> some View {
        let cover: (Int) -> Track? = { albums.isEmpty ? nil : albums[$0 % albums.count].cover }
        switch id {
        case 0, 6: CDDisc(track: cover(id))
        case 1: JewelCase(track: cover(1), title: albums.first?.title ?? "Platine")
        case 2, 4:
            ArtworkView(track: cover(id), animated: false, small: true, cornerRadius: 6, bordered: false)
                .shadow(color: Color(hex: 0x001E46).opacity(0.35), radius: 14, y: 10)
        case 3: VinylDisc()
        case 5:
            Image(systemName: "music.note")
                .resizable().scaledToFit()
                .foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xDFE7EC), Color(hex: 0x9FB2BF), Color(hex: 0xF4F8FA)], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color(hex: 0x001E46).opacity(0.3), radius: 8, y: 8)
        default: Cassette()
        }
    }
}

struct VinylDisc: View {
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(stops: [
                .init(color: Color(hex: 0x111111), location: 0.22), .init(color: Color(hex: 0x1D1D1F), location: 0.4),
                .init(color: Color(hex: 0x111111), location: 0.41), .init(color: Color(hex: 0x232325), location: 0.6),
                .init(color: Color(hex: 0x101012), location: 0.61), .init(color: Color(hex: 0x1B1B1D), location: 0.8),
                .init(color: Color(hex: 0x0C0C0D), location: 1),
            ], center: .center, startRadius: 0, endRadius: 60))
            Circle().fill(AngularGradient(stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.18), location: 0.08),
                                                  .init(color: .clear, location: 0.16), .init(color: .clear, location: 0.5),
                                                  .init(color: .white.opacity(0.12), location: 0.58), .init(color: .clear, location: 0.66),
                                                  .init(color: .clear, location: 1)], center: .center))
            Circle().fill(Color(hex: 0xE85D4A)).scaleEffect(0.36)
            Circle().fill(Color(hex: 0x111111)).scaleEffect(0.06)
        }
        .shadow(color: Color(hex: 0x001E46).opacity(0.35), radius: 14, y: 10)
    }
}

struct Cassette: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Color(hex: 0xF4F4F6), Color(hex: 0xD9DBE0)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xFA2D48)).frame(height: w * 0.1).padding(.horizontal, w * 0.08).padding(.top, w * 0.05)
                RoundedRectangle(cornerRadius: 5).fill(Color(hex: 0x2B2D33))
                    .frame(height: w * 0.24).padding(.horizontal, w * 0.14).padding(.top, w * 0.2)
                    .overlay(alignment: .top) {
                        HStack(spacing: w * 0.18) {
                            Circle().fill(Color(hex: 0xE9E9EE)).frame(width: w * 0.13).overlay(Circle().fill(Color(hex: 0x2B2D33)).scaleEffect(0.35))
                            Circle().fill(Color(hex: 0xE9E9EE)).frame(width: w * 0.13).overlay(Circle().fill(Color(hex: 0x2B2D33)).scaleEffect(0.35))
                        }
                        .padding(.top, w * 0.255)
                    }
            }
            .frame(width: w, height: w * 0.64)
            .frame(maxHeight: .infinity)
        }
        .shadow(color: Color(hex: 0x001E46).opacity(0.3), radius: 14, y: 10)
    }
}

/// Le fond animé du lecteur : la pochette agrandie et très floue, en plusieurs couches qui tournent
/// et dérivent doucement, comme dans Apple Music.
struct PlatineArtBackground: View {
    let track: Track?
    let tint: Color
    /// Ajoute la pochette animée (vidéo) floutée par-dessus.
    var motion = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                let side = max(g.size.width, g.size.height) * 1.3
                ZStack {
                    tint.mix(.black, 0.35)
                    layer(side: side)
                        .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 90) * 4))
                        .offset(x: sin(t / 7) * g.size.width * 0.18, y: cos(t / 9) * g.size.height * 0.12)
                    layer(side: side * 0.8)
                        .rotationEffect(.degrees(-t.truncatingRemainder(dividingBy: 120) * 3))
                        .offset(x: cos(t / 8) * g.size.width * 0.25, y: sin(t / 6) * g.size.height * 0.2)
                        .opacity(0.85)
                        .blendMode(.plusLighter)
                    layer(side: side * 0.6)
                        .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 72) * 5))
                        .offset(x: sin(t / 5) * g.size.width * 0.2, y: sin(t / 11) * g.size.height * 0.25)
                        .opacity(0.7)
                }
                .frame(width: g.size.width, height: g.size.height)
                .overlay {
                    if motion {
                        ArtworkView(track: track, animated: true, cornerRadius: 0, bordered: false)
                            .frame(width: side * 0.85, height: side * 0.85)
                            .opacity(0.75)
                    }
                }
                .blur(radius: 60)
                .saturation(1.4)
                .overlay(Color.black.opacity(0.28))
                .clipped()
            }
        }
        .animation(.easeInOut(duration: 1), value: track?.id)
        .accessibilityHidden(true)
    }

    private func layer(side: CGFloat) -> some View {
        ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
            .frame(width: side, height: side)
    }
}

// MARK: Vrai Liquid Glass d'iOS 26 (verre dépoli sur les versions plus anciennes)

extension View {
    @ViewBuilder func platineGlass<S: Shape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }
}

// MARK: Boîtiers 3D en image (Bibliothèque)

/// Le vrai modèle 3D du boîtier, photographié une fois puis gardé en mémoire (la grille reste fluide).
@MainActor
enum CaseSnapshots {
    static var cache: [String: UIImage] = [:]
    private static var renderer: SCNRenderer?

    static func image(for album: AlbumInfo, library: Library, settings: AppSettings) -> UIImage? {
        let builder = AlbumNodeBuilder(library: library, settings: settings)
        let key = builder.signature(album, .cd, [])
        if let i = cache[key] { return i }
        let scene = SCNScene()
        Studio.addLights(to: scene, withFloor: false)
        scene.background.contents = UIColor.clear
        let n = builder.make(album, format: .cd, badges: [], extras: false)
        n.setWrapVisible(false)
        // Bien droit, de face.
        n.root.eulerAngles = SCNVector3(0, 0, 0)
        scene.rootNode.addChildNode(n.root)
        let cam = SCNNode()
        let c = SCNCamera()
        c.fieldOfView = 22
        cam.camera = c
        cam.position = SCNVector3(0, 0, 3.9)
        cam.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(cam)
        let r = renderer ?? SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer = r
        r.scene = scene
        r.pointOfView = cam
        let img = r.snapshot(atTime: 0, with: CGSize(width: 440, height: 440), antialiasingMode: .multisampling4X)
        cache[key] = img
        return img
    }
}

struct CaseSnapshotView: View {
    let album: AlbumInfo
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .shadow(color: Color(hex: 0x142838).opacity(0.28), radius: 10, y: 10)
                    .transition(.opacity)
            } else {
                JewelCase(track: album.cover, title: album.title, tilt: false).opacity(0.0001)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: album.id + (library.artworkURL(album.cover)?.lastPathComponent ?? "")) {
            await Task.yield()
            let img = CaseSnapshots.image(for: album, library: library, settings: settings)
            withAnimation(.easeOut(duration: 0.25)) { image = img }
        }
        .accessibilityLabel(album.title)
    }
}

// MARK: Thème d'album : la pochette (animée si elle l'est) floue qui bouge en fond

struct PlatineAlbumSky: View {
    @Environment(Library.self) private var library
    @AppStorage(PlatineTheme.albumKey) private var albumID = ""

    var body: some View {
        let a = library.album(albumID)
        let tint = a.flatMap { library.dominantColor(for: $0.cover) } ?? Color(hex: 0x2A2A33)
        ZStack {
            PlatineArtBackground(track: a?.cover, tint: tint, motion: true)
            // Assombri en bas pour que tout reste lisible.
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// Fond et couleurs du thème pour les sous-menus (feuilles de modification, import, réglages).
struct PlatineThemedSheet: ViewModifier {
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0

    func body(content: Content) -> some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), PlatineTheme.backdrops.count - 1)]
        content
            .background { PlatineSky() }
            .presentationBackground { PlatineSky() }
            .environment(\.colorScheme, b.scheme)
            .tint(PlatineTheme.accent(accentIndex))
    }
}

extension View {
    func platineThemed() -> some View { modifier(PlatineThemedSheet()) }
}

#if compiler(>=6.2)
/// Le mini lecteur dans la barre Liquid Glass d'iOS 26 (le verre est fourni par iOS).
@available(iOS 26.0, *)
struct PlatineAccessory: View {
    var zoom: Namespace.ID
    var open: () -> Void
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var taps = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        HStack(spacing: 10) {
            CDDisc(track: t, spinning: player.isPlaying, rate: player.effect.rate)
                .frame(width: 32, height: 32)
                .zoomSource("platineNowPlaying", in: zoom)
            VStack(alignment: .leading, spacing: 0) {
                Text(t?.title ?? "Pas de lecture en cours").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let t, placement != .inline {
                    Text(t.displayArtist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { taps += 1; player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18))
                    .frame(width: 34, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(t == nil)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
            if placement != .inline {
                Button { taps += 1; player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 16)).frame(width: 32, height: 36)
                }
                .disabled(t == nil)
                .accessibilityLabel("Suivant")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}
#endif

/// « À suivre », comme Apple Music : les titres qui viennent, aléatoire et répéter en haut.
struct PlatineQueue: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    toggle("shuffle", on: player.shuffle) { player.setShuffle(!player.shuffle) }
                        .accessibilityLabel("Aléatoire")
                    toggle(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off) { player.cycleRepeat() }
                        .accessibilityLabel("Répéter")
                }
                .padding(.bottom, 18)
                if !player.upNext.isEmpty {
                    HStack {
                        Text("À suivre dans la file").font(.system(size: 17, weight: .bold))
                        Spacer()
                        Button("Effacer") { player.clearUpNext() }.font(.system(size: 15)).foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(.bottom, 6)
                    ForEach(player.upNext, id: \.self) { row($0) }
                        .padding(.bottom, 14)
                }
                Text("À suivre").font(.system(size: 17, weight: .bold)).padding(.bottom, 6)
                ForEach(player.upcomingInQueue.map { player.queue[$0] }, id: \.self) { row($0) }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                     .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }

    private func toggle(_ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.8) : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(on ? Color.white.opacity(0.85) : Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
    }

    @ViewBuilder private func row(_ id: UUID) -> some View {
        if let n = library.track(id) {
            HStack(spacing: 12) {
                ArtworkView(track: n, animated: false, small: true, cornerRadius: 5, bordered: false)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title).font(.system(size: 15)).lineLimit(1)
                    Text(n.displayArtist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                if let i = player.queue.firstIndex(of: id) { player.jump(toQueueIndex: i) }
            }
        }
    }
}
