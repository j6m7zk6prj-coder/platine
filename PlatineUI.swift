import SwiftUI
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
    ]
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
    var accent: Color { PlatineTheme.accents[min(max(accentIndex, 0), PlatineTheme.accents.count - 1)].1 }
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
            t.foregroundStyle(PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)].text)
        }
    }
}

// MARK: CD et boîtier de CD

/// Un CD réaliste : bord argenté, pochette imprimée, reflets irisés, moyeu transparent, trou.
struct CDDisc: View {
    let track: Track?
    var spinning = false
    @State private var angle = 0.0

    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                Circle().fill(AngularGradient(colors: [Color(hex: 0xD9DDE2), Color(hex: 0xF7F7F9), Color(hex: 0xC6CCD3), .white,
                                                       Color(hex: 0xCFD5DB), Color(hex: 0xF2F2F4), Color(hex: 0xD9DDE2)], center: .center))
                ZStack {
                    ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
                    Circle().fill(AngularGradient(stops: [
                        .init(color: .clear, location: 0.0), .init(color: .clear, location: 0.08),
                        .init(color: Color(red: 1, green: 0.47, blue: 0.78).opacity(0.22), location: 0.11),
                        .init(color: Color(red: 0.47, green: 0.78, blue: 1).opacity(0.28), location: 0.14),
                        .init(color: Color(red: 1, green: 0.98, blue: 0.67).opacity(0.22), location: 0.17),
                        .init(color: .clear, location: 0.21), .init(color: .clear, location: 0.58),
                        .init(color: Color(red: 0.47, green: 1, blue: 0.78).opacity(0.2), location: 0.61),
                        .init(color: Color(red: 0.63, green: 0.55, blue: 1).opacity(0.25), location: 0.64),
                        .init(color: .clear, location: 0.68), .init(color: .clear, location: 1),
                    ], center: .center, angle: .degrees(210)))
                }
                .frame(width: s * 0.94, height: s * 0.94)
                .clipShape(Circle())
                .rotationEffect(.degrees(angle))
                Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear, .clear, .white.opacity(0.18)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                // moyeu transparent
                Circle().fill(Color(white: 0.92).opacity(0.6)).frame(width: s * 0.32, height: s * 0.32)
                    .overlay(Circle().stroke(.white.opacity(0.75), lineWidth: max(1, s * 0.01)))
                Circle().strokeBorder(Color(white: 0.8).opacity(0.6), lineWidth: s * 0.03).frame(width: s * 0.2, height: s * 0.2)
                Circle().fill(Color.black.opacity(0.55)).frame(width: s * 0.11, height: s * 0.11)
                    .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 1))
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
        .compositingGroup()
        .shadow(color: Color(hex: 0x142838).opacity(0.3), radius: 12, y: 8)
        .onAppear { if spinning { spin() } }
        .onChange(of: spinning) { _, on in if on { spin() } else { withAnimation(.easeOut(duration: 0.6)) { angle = angle.rounded() } } }
        .accessibilityHidden(true)
    }

    private func spin() {
        withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { angle += 360 }
    }
}

/// Un boîtier de CD en volume : face avec charnière et reflet du plastique, tranche noire, dessus.
struct JewelCase: View {
    let track: Track?
    let title: String
    var tilt = true

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let depth = max(8, w * 0.08)
            ZStack(alignment: .topLeading) {
                // tranche (côté gauche)
                LinearGradient(colors: [Color(hex: 0x1B1D20), Color(hex: 0x2A2D31)], startPoint: .leading, endPoint: .trailing)
                    .overlay(
                        Text(title.uppercased())
                            .font(.system(size: max(6, depth * 0.45), weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .rotationEffect(.degrees(90))
                    )
                    .clipped()
                    .overlay(Rectangle().stroke(.white.opacity(0.6), lineWidth: 0.6))
                    .frame(width: depth, height: h)
                    .transformEffect(CGAffineTransform(a: 1, b: depth * 0.35 / depth, c: 0, d: 1, tx: 0, ty: -depth * 0.35))
                // face avant
                ZStack(alignment: .leading) {
                    ArtworkView(track: track, animated: false, small: true, cornerRadius: 0, bordered: false)
                        .padding(.leading, w * 0.09)
                    LinearGradient(colors: [.white.opacity(0.75), Color(hex: 0xD2DCE4).opacity(0.55), .white.opacity(0.7), Color(hex: 0xBEC8D2).opacity(0.5)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: w * 0.09)
                        .overlay(alignment: .trailing) { Color.white.opacity(0.9).frame(width: 1) }
                    LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0), .init(color: .clear, location: 0.3),
                                           .init(color: .clear, location: 0.62), .init(color: .white.opacity(0.22), location: 0.7),
                                           .init(color: .clear, location: 0.78)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.85), lineWidth: 1))
                .frame(width: w - depth, height: h - depth * 0.35)
                .offset(x: depth, y: 0)
            }
        }
        .aspectRatio(1.08, contentMode: .fit)
        .compositingGroup()
        .shadow(color: Color(hex: 0x142838).opacity(0.3), radius: 10, x: 4, y: 10)
        .rotation3DEffect(.degrees(tilt ? 10 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .rotation3DEffect(.degrees(tilt ? -14 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
    }
}

// MARK: Racine

struct PlatineRoot: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    /// L'animation de lancement se joue à chaque ouverture de l'app.
    @State private var showLaunch = true
    @AppStorage("platineReplayLaunch") private var replay = false
    @AppStorage("platineAccent") private var accentIndex = 0
    @State private var tab = 0
    @State private var showPlayer = false
    @State private var showSettings = false
    @Namespace private var zoom

    var body: some View {
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
        ZStack {
            PlatineSky()
            ZStack {
                NavigationStack { PlatineHome(showSettings: $showSettings) }
                    .opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                NavigationStack { PlatineLibrary(showSettings: $showSettings) }
                    .opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                NavigationStack { PlatineSearch() }
                    .opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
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
        .sheet(isPresented: $showPlayer) {
            PlatinePlayer()
                .zoomTransition("platineNowPlaying", in: zoom)
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showSettings) { PlatineSettings() }
        .background { SimpleChorusHaptics() }
        .sensoryFeedback(.success, trigger: SimpleFeedback.shared.success)
        .tint(accent)
        .scrollIndicators(.hidden)
    }
}

// MARK: Barre d'onglets et mini lecteur (verre sombre)

struct PlatineTabBar: View {
    @Binding var tab: Int
    @AppStorage("platineAccent") private var accentIndex = 0

    var body: some View {
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
        HStack(spacing: 0) {
            item(0, "Accueil", "house.fill")
            item(1, "Bibliothèque", "square.stack.fill")
            item(2, "Recherche", "magnifyingglass")
        }
        .padding(5)
        .frame(height: 64)
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .background(Color(white: 0.16).opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .tint(accent)
        .sensoryFeedback(.selection, trigger: tab)
    }

    private func item(_ i: Int, _ title: String, _ icon: String) -> some View {
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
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
            CDDisc(track: t, spinning: player.isPlaying)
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
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .background(Color(white: 0.16).opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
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
            PlatineDeviceBadge()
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
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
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
                .foregroundStyle(PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)].text)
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
    @State private var drag: CGFloat = 0
    @State private var openAlbum: String?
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
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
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
                        .frame(height: 380)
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
                    Button { pickForMe(albums.count) } label: {
                        Label("Choisis pour moi", systemImage: "shuffle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 22)
                            .frame(height: 46)
                            .background(.white.opacity(0.24), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                }
            }
            .padding(.bottom, 30)
        }
        .background { PlatineSky() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openAlbum) { PlatineAlbumView(albumID: $0) }
        .sensoryFeedback(.selection, trigger: index)
        .sensoryFeedback(.impact(weight: .medium), trigger: bump)
    }

    private func carousel(_ albums: [AlbumInfo]) -> some View {
        GeometryReader { g in
            ZStack {
                ForEach(Array(albums.enumerated()), id: \.element.id) { i, a in
                    let d = CGFloat(i - index) + drag / 150
                    let ad = abs(d)
                    let isOut = out == a.id && i == index
                    ZStack {
                        CDDisc(track: a.cover, spinning: isOut)
                            .frame(width: 186, height: 186)
                            .offset(x: 10, y: isOut ? -112 : 6)
                            .animation(.spring(response: 0.6, dampingFraction: 0.62), value: isOut)
                        JewelCase(track: a.cover, title: a.title, tilt: false)
                            .frame(width: 230)
                    }
                    .frame(width: 230, height: 214)
                    .rotation3DEffect(.degrees(Double(max(-1, min(1, d))) * -38), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .scaleEffect(1 - min(ad, 1.5) * 0.18)
                    .offset(x: d * 150)
                    .opacity(ad > 2.2 ? 0 : 1)
                    .brightness(ad > 0.5 ? -0.05 : 0)
                    .zIndex(10 - Double(ad))
                    .onTapGesture {
                        if i != index {
                            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { index = i; out = nil }
                        } else if out == a.id {
                            openAlbum = a.id
                        } else {
                            // 1er appui : le CD sort de sa boîte (petite vibration). 2e appui : l'album s'ouvre.
                            out = a.id
                            bump += 1
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(a.title)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .offset(y: 60)
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in drag = v.translation.width }
                    .onEnded { v in
                        let move = Int((-v.translation.width - v.predictedEndTranslation.width * 0.2) / 150 + (v.translation.width < 0 ? 0.5 : -0.5))
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                            index = max(0, min(albums.count - 1, index + move))
                            drag = 0
                            out = nil
                        }
                    }
            )
        }
    }

    private func pickForMe(_ count: Int) {
        guard count > 1 else { return }
        let target = Int.random(in: 0..<count)
        var steps = 10 + Int.random(in: 0...4)
        var delay = 0.07
        func tick() {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { index = (index + 1) % count; out = nil }
            steps -= 1
            if steps > 0 || index != target {
                delay *= 1.1
                DispatchQueue.main.asyncAfter(deadline: .now() + min(delay, 0.3)) { tick() }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if let id = recent[safe: index]?.id { out = id; bump += 1 }
                }
            }
        }
        tick()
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
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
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
                                    JewelCase(track: a.cover, title: a.title)
                                        .padding(.bottom, 12)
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
        .navigationDestination(isPresented: $showWifi) { WifiTransferView() }
        .fileImporter(isPresented: $pickFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                picked = urls
                reviewing = true
            }
        }
        .sheet(isPresented: $reviewing) { SimpleImportReview(urls: picked, mode: importMode ?? .loose) }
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
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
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
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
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
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0
    @State private var editing = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
        ZStack(alignment: .topLeading) {
            if let a = library.album(albumID) {
                ScrollView {
                    VStack(spacing: 0) {
                        ArtworkView(track: a.cover, animated: true, cornerRadius: 6, bordered: false)
                            .frame(width: 250, height: 250)
                            .shadow(color: Color(hex: 0x142838).opacity(0.35), radius: 24, y: 16)
                            .padding(.top, 64)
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
            } else {
                SimpleEmpty(icon: "square.stack", title: "Album introuvable", text: "").foregroundStyle(b.text)
            }
            HStack {
                PlatineCircleButton(icon: "chevron.left", label: "Retour") { dismiss() }
                Spacer()
                if library.album(albumID) != nil {
                    Menu {
                        Button("Modifier l’album", systemImage: "pencil") { editing = true }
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
    }

    private func glassButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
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
    @Environment(\.dismiss) private var dismiss
    @State private var showLyrics = false

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        let base = t.flatMap { library.dominantColor(for: $0) } ?? Color(hex: 0x3D8BE0)
        let top = base.mix(Color(hex: 0x3D8BE0), 0.35)
        VStack(spacing: 0) {
            Capsule().fill(.white.opacity(0.45)).frame(width: 40, height: 5).padding(.top, 10)
                .onTapGesture { dismiss() }
            Text(UserDefaults.standard.string(forKey: SimpleSource.key) ?? "")
                .font(.system(size: 13, weight: .semibold)).opacity(0.7).lineLimit(1)
                .padding(.top, 14)
            Group {
                if showLyrics, let t {
                    SimpleLyrics(track: t)
                        .transition(.opacity)
                } else {
                    ArtworkView(track: t, animated: true, cornerRadius: 10, bordered: false)
                        .aspectRatio(1, contentMode: .fit)
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 20)
                        .scaleEffect(player.isPlaying ? 1 : 0.86)
                        .animation(.spring(response: 0.5, dampingFraction: 0.65), value: player.isPlaying)
                        .padding(.horizontal, 28)
                        .padding(.top, 24)
                        .transition(.opacity)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t?.title ?? "").font(.system(size: 22, weight: .bold)).lineLimit(1)
                    Text(t?.displayArtist ?? "").font(.system(size: 18)).opacity(0.7).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            SimpleScrubber().padding(.top, 14)
            HStack {
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 30)) }
                    .accessibilityLabel("Précédent")
                Spacer()
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 46))
                        .frame(width: 60, height: 60)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
                Spacer()
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)) }
                    .accessibilityLabel("Suivant")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 48)
            .padding(.top, 18)
            HStack(spacing: 56) {
                Button { withAnimation(.easeInOut(duration: 0.3)) { showLyrics.toggle() } } label: {
                    Image(systemName: "quote.bubble").font(.system(size: 20))
                        .foregroundStyle(showLyrics ? Color.white : Color.white.opacity(0.6))
                        .frame(width: 44, height: 44)
                        .background(showLyrics ? Color.white.opacity(0.18) : .clear, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Paroles")
                SimpleSpeedMenu()
            }
            .padding(.top, 18)
            .padding(.bottom, 18)
        }
        .foregroundStyle(.white)
        .background {
            LinearGradient(colors: [top, top.mix(.black, 0.55)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: t?.id)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: player.currentID) { _, id in if id == nil { dismiss() } }
    }
}

// MARK: Réglages

struct PlatineSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @AppStorage("platineBackdrop") private var backdropIndex = 0
    @AppStorage("platineAccent") private var accentIndex = 0
    @AppStorage("platineChrome") private var chrome = true
    @AppStorage("simpleChorusHaptic") private var chorusHaptic = true
    @AppStorage("platineReplayLaunch") private var replay = false

    var body: some View {
        let b = PlatineTheme.backdrops[min(max(backdropIndex, 0), 6)]
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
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
                        swatches(PlatineTheme.backdrops.map { ($0.name, AnyShapeStyle(LinearGradient(colors: [$0.top, $0.bottom], startPoint: .top, endPoint: .bottom))) },
                                 selected: $backdropIndex)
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
        .sensoryFeedback(.selection, trigger: backdropIndex)
        .sensoryFeedback(.selection, trigger: accentIndex)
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
        let accent = PlatineTheme.accents[min(max(accentIndex, 0), 5)].1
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
