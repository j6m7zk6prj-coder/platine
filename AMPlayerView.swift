import SwiftUI
import AVFoundation
import Combine

// Lecteur plein écran d'Apple Music, reproduit à partir de mesures au pixel sur des captures
// d'iPhone 13 (390 × 844 pt, marge haute 47 pt). Toutes les positions ci-dessous sont celles
// relevées sur cet écran ; sur un autre iPhone, le bas reste accroché au bas et le haut au haut.

enum AMScreen {
    /// Marge haute réelle (encoche / Dynamic Island).
    static var safeTop: CGFloat {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return w?.safeAreaInsets.top ?? 47
    }
}

/// Mesures relevées (pt).
private enum M {
    static let side: CGFloat = 32
    // Haut (depuis le haut de l'écran de 844)
    static let grabberY: CGFloat = 56
    static let headerArtTop: CGFloat = 80
    static let headerArt: CGFloat = 72
    static let headerArtRadius: CGFloat = 9
    static let headerTitleBaseline: CGFloat = 111.7
    static let headerArtistBaseline: CGFloat = 132.3
    static let headerTextX: CGFloat = 116
    static let headerDotsY: CGFloat = 116
    static let pillsTop: CGFloat = 166.7
    static let pillH: CGFloat = 38
    static let pillW: CGFloat = 71.7
    static let pillGap: CGFloat = 13.3
    static let lyricsTop: CGFloat = 160
    static let activeLineTop: CGFloat = 220.5
    // Bas (depuis le haut de l'écran de 844, recalé sur la hauteur réelle)
    static let artBottom: CGFloat = 560
    static let titleBaseline: CGFloat = 485
    static let artistBaseline: CGFloat = 509
    static let dotsY: CGFloat = 490
    static let dotsX: CGFloat = 341.7
    static let scrubY: CGFloat = 549.5
    static let timesBaseline: CGFloat = 575
    static let controlsY: CGFloat = 638
    static let prevX: CGFloat = 88.2
    static let nextX: CGFloat = 301.8
    static let volumeY: CGFloat = 726.5
    static let volumeX0: CGFloat = 57
    static let volumeX1: CGFloat = 324.3
    static let iconsY: CGFloat = 778
    static let lyricsX: CGFloat = 80.7
    static let queueX: CGFloat = 309.3
    static let routeY: CGFloat = 811
    static let singBottom: CGFloat = 514
    static let singX: CGFloat = 339
}

/// Hauteur au-dessus de la ligne de base pour la police système (SF Pro).
private func ascent(_ size: CGFloat) -> CGFloat { size * 0.952 }

struct AMPlayer: View {
    enum Mode { case art, lyrics, queue }
    /// Mode à l'ouverture (utilisé par le mode démo).
    nonisolated(unsafe) static var initialMode: Mode = .art
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = AMPlayer.initialMode
    @State private var volume = VolumeModel()
    @State private var editing = false
    @State private var pull: CGFloat = 0
    @State private var idle = false
    /// La vidéo et le fond animé arrivent juste après l'ouverture : l'animation d'entrée reste fluide.
    @State private var appeared = false
    @State private var idleTask: Task<Void, Never>?
    @Namespace private var ns

    /// Comme Apple Music : en paroles, sans toucher l'écran, les commandes disparaissent après 3 s.
    private var controlsShown: Bool { !(mode == .lyrics && idle) }

    private func wake() {
        withAnimation(.easeInOut(duration: 0.3)) { idle = false }
        idleTask?.cancel()
        guard mode == .lyrics else { return }
        idleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, mode == .lyrics, player.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.5)) { idle = true }
        }
    }

    var body: some View {
        GeometryReader { g in
            let H = g.size.height
            let W = g.size.width
            let dy = H - 844                    // éléments du bas
            let ty = AMScreen.safeTop - 47      // éléments du haut
            let sx = W / 390                    // largeur (iPhone plus large ou plus étroit)
            let t = player.currentID.flatMap { library.track($0) }
            // Pochette animée haute d'Apple Music (3:4) si elle existe, sinon la pochette animée du morceau.
            let tall = settings.animatedArtwork ? t.flatMap { AMAppleMotion.shared.tallVideo(for: $0) } : nil
            let moving = tall != nil || t.flatMap { settings.animatedArtwork ? library.motion($0) : nil } != nil

            ZStack(alignment: .topLeading) {
                background(t, moving: moving, tall: tall, W: W, artBottom: M.artBottom + dy)

                // Poignée : 60 × 4, blanc 41 %
                Capsule().fill(.white.opacity(0.41))
                    .frame(width: 60, height: 4)
                    .position(x: W / 2, y: M.grabberY + ty)
                Color.clear.frame(width: 160, height: 34).contentShape(Rectangle())
                    .position(x: W / 2, y: M.grabberY + ty)
                    .onTapGesture { dismiss() }

                switch mode {
                case .art:
                    if !moving {
                        staticArt(t, W: W, top: 80.3 + ty)
                    }
                    titleBlock(t, dy: dy, W: W)
                case .lyrics:
                    header(t, ty: ty, W: W)
                    if let t {
                        SimpleLyrics(track: t)
                            .frame(width: W, height: max(0, (controlsShown ? (M.scrubY - 3.5 - 14 + dy) : H - 24) - (M.lyricsTop + ty)))
                            .offset(y: M.lyricsTop + ty)
                            .animation(.spring(response: 0.5, dampingFraction: 0.9), value: controlsShown)
                            .simultaneousGesture(TapGesture().onEnded { wake() })
                            .transition(.opacity)
                    }
                    AMSingButton()
                        .position(x: M.singX * sx, y: M.singBottom + dy - (player.singOn ? 39 : 19))
                        .opacity(controlsShown ? 1 : 0)
                        .allowsHitTesting(controlsShown)
                case .queue:
                    header(t, ty: ty, W: W)
                    AMQueue(width: W, top: M.pillsTop + ty)
                        .frame(width: W, height: max(0, (M.scrubY - 3.5 - 14 + dy) - (M.pillsTop + ty)))
                        .offset(y: M.pillsTop + ty)
                        .transition(.opacity)
                }

                Group {
                // Barre de lecture et temps
                    AMScrubber(width: W - 2 * M.side)
                        .frame(width: W - 2 * M.side, height: 48)
                        .position(x: W / 2, y: M.scrubY + dy - 14 + 24)

                    // Commandes
                    AMTransport(icon: "backward.fill", w: 39, h: 22, label: "Précédent") { player.previous() }
                        .position(x: M.prevX * sx, y: M.controlsY + dy)
                    AMTransport(icon: player.isPlaying ? "pause.fill" : "play.fill", w: 34, h: 39.7,
                                label: player.isPlaying ? "Pause" : "Lecture") { player.togglePlay() }
                        .position(x: W / 2, y: M.controlsY + dy)
                    AMTransport(icon: "forward.fill", w: 39, h: 22, label: "Suivant") { player.next() }
                        .position(x: M.nextX * sx, y: M.controlsY + dy)

                    // Volume
                    AMVolume(model: volume, x0: M.volumeX0 * sx, x1: W - (390 - M.volumeX1) * sx, W: W)
                        .frame(width: W, height: 30)
                        .position(x: W / 2, y: M.volumeY + dy)

                    // Paroles, AirPlay, À suivre
                    iconToggle("quote.bubble", w: 22, h: 20.6, on: mode == .lyrics, label: "Paroles") { switchTo(.lyrics) }
                        .position(x: M.lyricsX * sx, y: M.iconsY + dy)
                    RoutePicker()
                        .frame(width: 30, height: 30)
                        .position(x: W / 2, y: M.iconsY + dy)
                        .accessibilityLabel("AirPlay")
                    iconToggle("list.bullet", w: 21, h: 17, on: mode == .queue, label: "À suivre") { switchTo(.queue) }
                        .overlay(alignment: .topTrailing) {
                            if player.shuffle && mode != .queue {
                                Image(systemName: "shuffle").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 21, height: 21)
                                    .background(Color(white: 0.23), in: Circle())
                                    .offset(x: 8, y: -4)
                            }
                        }
                        .position(x: M.queueX * sx, y: M.iconsY + dy)

                    AMRouteName()
                        .frame(width: W - 40)
                        .position(x: W / 2, y: M.routeY + dy)
                }
                .opacity(controlsShown ? 1 : 0)
                .allowsHitTesting(controlsShown)
                .animation(.easeInOut(duration: 0.35), value: controlsShown)
            }
            .frame(width: W, height: H)
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .background(alignment: .topLeading) {
            HiddenVolumeView(model: volume)
                .frame(width: 1, height: 1).clipped().opacity(0.001).offset(x: -50, y: -50)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .offset(y: pull)
        .modifier(AMLegacyPull(pull: $pull, dismiss: { dismiss() }))
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $editing) { if let t = player.currentID.flatMap({ library.track($0) }) { SimpleEditSheet(target: .track(t.id)) } }
        .onChange(of: player.currentID) { _, id in if id == nil { dismiss() } }
        .onChange(of: mode) { _, _ in wake() }
        .onAppear {
            wake()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(550))
                withAnimation(.easeInOut(duration: 0.35)) { appeared = true }
            }
        }
    }

    // MARK: Fond

    @ViewBuilder private func background(_ t: Track?, moving: Bool, tall: URL?, W: CGFloat, artBottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if appeared { AMLLFluidBackground(track: t).transition(.opacity) } else { AMArtBackground(track: t) }
            if moving {
                // Mesuré sur les captures : la pochette fait 1,1 × la largeur (430 pt), son haut est à 45 pt ;
                // ses bords sont projetés au-dessus et en dessous.
                // Mesuré sur Apple Music : le bas reste lumineux jusqu'à ~470 pt, puis les traînées
                // descendent lentement jusqu'à ~700 pt, sur toute la largeur.
                AMProjectedArt(track: t, animated: appeared, size: W * 1.103, top: 45 + (artBottom - 560), width: W, below: 270,
                               fadeStart: 470 + (artBottom - 560), fadeEnd: 715 + (artBottom - 560), tall: tall)
                    .opacity(mode == .art ? 1 : 0)
                    .animation(.easeInOut(duration: 0.4), value: mode == .art)
            }
        }
    }

    // MARK: Pochette fixe (sans animation) : 326 pt, coins 10, rapetisse en pause

    private func staticArt(_ t: Track?, W: CGFloat, top: CGFloat) -> some View {
        // Mesuré : 341,4 pt de côté, de 24,3 à 365,7 pt, haut à 80,3 pt, coins de 10.
        let side = W - 48.6
        return ArtworkView(track: t, animated: false, cornerRadius: 10, bordered: false)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .matchedGeometryEffect(id: "art", in: ns)
            .shadow(color: .black.opacity(player.isPlaying ? 0.4 : 0.2), radius: player.isPlaying ? 28 : 12, y: player.isPlaying ? 16 : 6)
            .scaleEffect(player.isPlaying ? 1 : 0.78)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
            .position(x: W / 2, y: top + side / 2)
    }

    // MARK: Titre (20 pt semi-gras, artiste 20 pt à 46 %)

    private func titleBlock(_ t: Track?, dy: CGFloat, W: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 7.3) {
                Text(t?.title ?? "").font(.system(size: 20, weight: .semibold)).lineLimit(1)
                if t?.explicit == true { AMExplicitBadge(side: 14.4) }
            }
            .frame(width: W - 2 * M.side - 100, alignment: .leading)
            .offset(x: M.side, y: M.titleBaseline + dy - ascent(20))
            Text(t?.displayArtist ?? "").font(.system(size: 20)).foregroundStyle(.white.opacity(0.46)).lineLimit(1)
                .frame(width: W - 2 * M.side - 100, alignment: .leading)
                .offset(x: M.side, y: M.artistBaseline + dy - ascent(20))
            if let t {
                star(t).position(x: W - (390 - 293.7), y: M.dotsY + dy - 1)
                dots(t).position(x: W - (390 - M.dotsX), y: M.dotsY + dy)
            }
        }
        .id(t?.id)
        .transition(.opacity)
    }

    // MARK: En-tête compact (paroles, À suivre) : pochette 72 pt en (32, 80)

    private func header(_ t: Track?, ty: CGFloat, W: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ArtworkView(track: t, animated: false, small: true, cornerRadius: M.headerArtRadius, bordered: false)
                .frame(width: M.headerArt, height: M.headerArt)
                .clipShape(RoundedRectangle(cornerRadius: M.headerArtRadius, style: .continuous))
                .matchedGeometryEffect(id: "art", in: ns)
                .offset(x: M.side, y: M.headerArtTop + ty)
                .onTapGesture { switchTo(.art) }
            HStack(spacing: 6) {
                Text(t?.title ?? "").font(.system(size: 18, weight: .semibold)).lineLimit(1)
                if t?.explicit == true { AMExplicitBadge(side: 12.5) }
            }
            .frame(width: W - M.headerTextX - 120, alignment: .leading)
            .offset(x: M.headerTextX - 1, y: M.headerTitleBaseline + ty - ascent(18))
            Text(t?.displayArtist ?? "").font(.system(size: 16)).foregroundStyle(.white.opacity(0.57)).lineLimit(1)
                .frame(width: W - M.headerTextX - 120, alignment: .leading)
                .offset(x: M.headerTextX - 1, y: M.headerArtistBaseline + ty - ascent(16))
            if let t {
                star(t).position(x: W - (390 - 293.7), y: M.headerDotsY + ty - 1)
                dots(t).position(x: W - (390 - M.dotsX), y: M.headerDotsY + ty)
            }
        }
    }

    /// Étoile des favoris (22 × 21 pt), à gauche du ⋯.
    private func star(_ t: Track) -> some View {
        Button { library.toggleFavorite(t.id) } label: {
            Image(systemName: t.isFavorite ? "star.fill" : "star").resizable().scaledToFit()
                .frame(width: 22, height: 21)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: t.isFavorite)
        .accessibilityLabel(t.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris")
    }

    private func dots(_ t: Track) -> some View {
        AMTrackMenu(track: t, editing: $editing, inPlayer: true) {
            Image(systemName: "ellipsis").resizable().scaledToFit()
                .frame(width: 19, height: 4.5)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private func switchTo(_ m: Mode) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { mode = mode == m ? .art : m }
    }

    /// Icône du bas : 50 % de blanc ; activée, un rond blanc 47 % de 38 pt avec l'icône en creux.
    private func iconToggle(_ icon: String, w: CGFloat, h: CGFloat, on: Bool, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).resizable().scaledToFit()
                .frame(width: w, height: h)
                .foregroundStyle(on ? Color.black.opacity(0.85) : Color.white.opacity(0.5))
                .frame(width: 38, height: 38)
                .background(on ? Color.white.opacity(0.47) : .clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Le « E » : carré blanc 57 %, lettre en creux.
struct AMExplicitBadge: View {
    var side: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.2, style: .continuous)
            .fill(Color.white.opacity(0.57))
            .overlay {
                Text("E").font(.system(size: side * 0.72, weight: .bold)).foregroundStyle(.black.opacity(0.92))
            }
            .frame(width: side, height: side)
            .accessibilityLabel("Explicite")
    }
}

/// Le nom de la sortie audio (« AirPods de … ») : 13 pt semi-gras, 60 %.
struct AMRouteName: View {
    @State private var name = AMRouteName.current()
    var body: some View {
        Text(name ?? " ")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
                name = AMRouteName.current()
            }
    }
    static func current() -> String? {
        guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first, out.portType != .builtInSpeaker else { return nil }
        return out.portName
    }
}

/// Bouton de commande : symbole aux dimensions exactes, un rond apparaît sous le doigt.
struct AMTransport: View {
    let icon: String
    let w: CGFloat
    let h: CGFloat
    let label: String
    let action: () -> Void
    @State private var pressed = false
    @State private var taps = 0

    var body: some View {
        Image(systemName: icon).resizable().scaledToFit()
            .frame(width: w, height: h)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 84, height: 70)
            .background(Circle().fill(.white.opacity(pressed ? 0.12 : 0)).frame(width: 70, height: 70))
            .scaleEffect(pressed ? 0.85 : 1)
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

/// Barre d'Apple Music : 7 pt de haut, sans rond ; plus épaisse et plus claire sous le doigt.
struct AMBar: View {
    var value: Double
    var fill: Double
    var track: Double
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
                Rectangle().fill(.white.opacity(track))
                Rectangle().fill(.white.opacity(active ? 0.9 : fill)).frame(width: w * v)
            }
            .frame(height: active ? 12 : 7)
            .clipShape(Capsule())
            .scaleEffect(x: active ? 1.035 : 1, y: 1)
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

/// Barre de lecture (remplie à 46 %, piste 21 %) et temps (11,5 pt semi-gras, 26 %).
struct AMScrubber: View {
    let width: CGFloat
    @Environment(Player.self) private var player
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || dragValue != nil)) { _ in
            let dur = max(player.duration, 1)
            let value = dragValue ?? min(player.liveTime, dur)
            ZStack(alignment: .topLeading) {
                AMBar(value: value / dur, fill: 0.46, track: 0.21,
                      onChange: { dragValue = $0 * dur },
                      onEnd: { player.seek(to: $0 * dur); dragValue = nil })
                    .frame(width: width, height: 28)
                ZStack {
                    HStack {
                        Text(formatTime(value))
                        Spacer()
                        Text("−" + formatTime(max(0, dur - value)))
                    }
                    if let center {
                        Text(center)
                            .padding(.horizontal, 9)
                            .frame(height: 20)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(dragValue == nil ? 0.26 : 0.7))
                .frame(width: width)
                .offset(y: 39.5 - ascent(11.5))
            }
            .frame(width: width, height: 48, alignment: .topLeading)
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

/// Volume : barre de 57 à 324 pt (remplie à 60 %, piste 22 %), haut-parleurs à 48 %.
struct AMVolume: View {
    let model: VolumeModel
    let x0: CGFloat
    let x1: CGFloat
    let W: CGFloat
    var body: some View {
        ZStack {
            Image(systemName: "speaker.fill").resizable().scaledToFit().frame(width: 8, height: 11.6)
                .position(x: 38, y: 15)
            AMBar(value: Double(model.volume), fill: 0.6, track: 0.22,
                  onChange: { v in model.holding = true; model.set(Float(v)) },
                  onEnd: { _ in model.release() })
                .frame(width: x1 - x0, height: 30)
                .position(x: (x0 + x1) / 2, y: 15)
                .animation(model.holding ? nil : .easeOut(duration: 0.25), value: model.volume)
            Image(systemName: "speaker.wave.3.fill").resizable().scaledToFit().frame(width: 18.4, height: 13)
                .position(x: W - (390 - 346.5), y: 15)
        }
        .foregroundStyle(.white.opacity(0.48))
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(model.volume * 100)) %")
    }
}

/// Bouton « Sing » : rond de 38 pt (blanc 18 %) ; activé, capsule de 38 × 78 qui se remplit.
struct AMSingButton: View {
    @Environment(Player.self) private var player
    @State private var start: Double?

    var body: some View {
        let on = player.singOn
        let level = on ? 1 - player.voiceLevel : 0
        ZStack(alignment: .bottom) {
            Capsule().fill(Color.white.opacity(0.18))
            Rectangle().fill(Color.white.opacity(0.6)).frame(height: 78 * level)
            Image(systemName: "music.mic").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.75) : .white)
                .frame(width: 38, height: 38)
        }
        .frame(width: 38, height: on ? 78 : 38)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: on)
        .onTapGesture { player.setSing(!on) }
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { v in
                if !player.singOn { player.setSing(true) }
                if start == nil { start = player.voiceLevel }
                player.setVoiceLevel((start ?? 0.12) + Double(v.translation.height / 78))
            }
            .onEnded { _ in start = nil })
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel("Sing")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// « À suivre » : 4 capsules de 71,7 × 38 (écart 13,3), puis la liste (lignes de 56 pt).
struct AMQueue: View {
    let width: CGFloat
    let top: CGFloat
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage(SimpleSource.key) private var storedSource = ""
    private var source: String {
        if !storedSource.isEmpty { return storedSource }
        return player.currentID.flatMap { library.track($0) }?.album ?? ""
    }

    var body: some View {
        let pw = (width - 2 * 32 - 3 * 13.3) / 4
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13.3) {
                pill("shuffle", on: player.shuffle, w: pw, label: "Aléatoire") { player.setShuffle(!player.shuffle) }
                pill(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, w: pw, label: "Répéter") { player.cycleRepeat() }
                pill("music.mic", on: player.singOn, w: pw, label: "Sing") { player.setSing(!player.singOn) }
                Menu {
                    Button("Désactivée") { player.setSleepTimer(minutes: nil) }
                    Button("Fin du morceau") { player.setSleepAtTrackEnd() }
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.setSleepTimer(minutes: m) } }
                } label: { pillLabel("moon.zzz", on: player.sleepActive, w: pw) }
                .accessibilityLabel("Minuterie")
            }
            .padding(.horizontal, 32)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Comme Apple Music : l'historique est au-dessus, on le voit en remontant.
                        let history = Array(library.recentlyPlayed.filter { $0.id != player.currentID }.prefix(30).reversed())
                        if !history.isEmpty {
                            historyTitle
                            ForEach(history) { row($0.id, upNext: false) }
                        }
                        Color.clear.frame(height: 1).id("now")
                        if !player.upNext.isEmpty {
                            section("À suivre", nil, clear: true)
                            ForEach(player.upNext, id: \.self) { row($0, upNext: true) }
                        }
                        let upcoming = player.upcomingInQueue.map { player.queue[$0] }
                        if upcoming.isEmpty && player.upNext.isEmpty {
                            Text("Pour continuer à écouter de la musique, ajoute des morceaux à la file ou active la répétition.")
                                .font(.system(size: 15)).foregroundStyle(.white.opacity(0.45))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        } else {
                            section("Poursuivre la lecture", source.isEmpty ? nil : "De \(source)", clear: false)
                            ForEach(upcoming, id: \.self) { row($0, upNext: false) }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 20)
                }
                .onAppear { proxy.scrollTo("now", anchor: .top) }
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.025),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    /// « Historique » (18 pt gras), comme sur la vidéo d'Apple Music.
    private var historyTitle: some View {
        Text("Historique").font(.system(size: 18, weight: .bold))
            .padding(.top, 16).padding(.bottom, 8)
    }

    // « Poursuivre la lecture » : 18 pt gras (ligne de base à 238,7) ; « De … » 15 pt à 50 %.
    private func section(_ title: String, _ subtitle: String?, clear: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 18, weight: .bold))
                if let subtitle { Text(subtitle).font(.system(size: 15)).foregroundStyle(.white.opacity(0.5)).padding(.top, 1) }
            }
            Spacer()
            if clear { Button("Effacer") { player.clearUpNext() }.font(.system(size: 15)).foregroundStyle(.white.opacity(0.6)) }
        }
        .padding(.top, 238.7 - 204.7 - ascent(18))
        .padding(.bottom, subtitle == nil ? 8 : 11)
    }

    private func pillLabel(_ icon: String, on: Bool, w: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(on ? Color.black.opacity(0.85) : Color.white)
            .frame(width: w, height: 38)
            .background(on ? Color.white.opacity(0.54) : Color.white.opacity(0.096), in: Capsule())
    }

    private func pill(_ icon: String, on: Bool, w: CGFloat, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(icon, on: on, w: w) }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: on)
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    // Ligne : pochette 48 pt (coins 5), titre 18 pt, artiste 14 pt à 55 %, poignée 21 × 10,6 à 25 %.
    @ViewBuilder private func row(_ id: UUID, upNext: Bool) -> some View {
        if let n = library.track(id) {
            HStack(spacing: 13) {
                ArtworkView(track: n, animated: false, small: true, cornerRadius: 5, bordered: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(n.title).font(.system(size: 18)).lineLimit(1).layoutPriority(1)
                        if n.explicit { AMExplicitBadge(side: 12.5) }
                    }
                    Text(n.displayArtist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "line.3.horizontal").resizable().scaledToFit()
                    .frame(width: 21, height: 10.6)
                    .foregroundStyle(.white.opacity(0.25))
                    .padding(.trailing, 4)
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

// MARK: Pochette « projetée » (comme Apple Music et l'écran verrouillé)

/// Les dernières (ou premières) lignes de pixels de la pochette, pour les étirer en traînées.
@MainActor
enum AMStrip {
    private static var cache: [String: UIImage] = [:]

    static func strip(_ img: UIImage, key: String, top: Bool) -> UIImage? {
        let k = key + (top ? "-t" : "-b")
        if let c = cache[k] { return c }
        guard let cg = img.cgImage else { return nil }
        let rows = max(2, Int(Double(cg.height) * 0.012))
        let y = top ? 0 : cg.height - rows
        guard let part = cg.cropping(to: CGRect(x: 0, y: y, width: cg.width, height: rows)) else { return nil }
        let out = UIImage(cgImage: part, scale: img.scale, orientation: img.imageOrientation)
        cache[k] = out
        return out
    }
}

/// La pochette (animée ou non) de côté `size`, posée à `top`, centrée sur la largeur `width`.
/// Au-dessus et en dessous, ses bords sont étirés en traînées floues qui se fondent dans le fond :
/// c'est la « projection » d'Apple Music, pas un simple flou.
struct AMProjectedArt: View {
    let track: Track?
    var animated: Bool
    let size: CGFloat
    let top: CGFloat
    let width: CGFloat
    var below: CGFloat = 150
    /// Fondu final (en pt depuis le haut de la vue) : opaque jusqu'à `fadeStart`, invisible à `fadeEnd`.
    var fadeStart: CGFloat
    var fadeEnd: CGFloat
    /// Vidéo haute (3:4) d'Apple Music : affichée sur toute la largeur, depuis le haut de l'écran.
    var tall: URL? = nil
    @Environment(Library.self) private var library

    var body: some View {
        let still = track.flatMap { library.image(for: $0) ?? library.thumbnail(for: $0) }
        let key = track?.id.uuidString ?? ""
        let total = top + size + below
        let video = animated ? track.flatMap { library.motion($0) }.flatMap { $0.kind == .video ? $0.url : nil } : nil
        Group {
            if animated, let tall {
                AMMotionStage(url: tall, size: width, aspect: 4 / 3, top: 0, below: max(60, total - width * 4 / 3))
            } else if let video {
                AMMotionStage(url: video, size: size, top: top, below: below)
            } else {
                stillStage(still: still, key: key)
            }
        }
        .frame(width: width, height: total, alignment: .top)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: min(1, fadeStart / total)),
                                     .init(color: .black.opacity(0.8), location: min(1, (fadeStart + (fadeEnd - fadeStart) * 0.15) / total)),
                                     .init(color: .black.opacity(0.55), location: min(1, (fadeStart + (fadeEnd - fadeStart) * 0.4) / total)),
                                     .init(color: .black.opacity(0.25), location: min(1, (fadeStart + (fadeEnd - fadeStart) * 0.7) / total)),
                                     .init(color: .clear, location: min(1, fadeEnd / total))],
                             startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func stillStage(still: UIImage?, key: String) -> some View {
        ZStack(alignment: .top) {
            // Bords étirés : le haut vers le haut, le bas vers le bas, en traînées douces.
            if let still, top > 0, let s = AMStrip.strip(still, key: key, top: true) {
                Image(uiImage: s).resizable()
                    .frame(width: size, height: top + 4)
                    .blur(radius: 10, opaque: true)
            }
            if let still, let s = AMStrip.strip(still, key: key, top: false) {
                Image(uiImage: s).resizable()
                    .frame(width: size, height: below + 4)
                    .blur(radius: 12, opaque: true)
                    .offset(y: top + size - 2)
            }
            ArtworkView(track: track, animated: animated, cornerRadius: 0, bordered: false)
                .frame(width: size, height: size)
                .overlay {
                    // Le bas se floute de plus en plus avant de partir en traînées.
                    if let still {
                        Image(uiImage: still).resizable().scaledToFill()
                            .frame(width: size, height: size).clipped()
                            .blur(radius: 12, opaque: true)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.72), .init(color: .black, location: 0.97)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .offset(y: top)
        }
    }
}

/// Glisser vers le bas pour fermer, seulement avant iOS 18 (après, le zoom d'iOS s'en charge,
/// et deux gestes en même temps faisaient sauter l'animation).
struct AMLegacyPull: ViewModifier {
    @Binding var pull: CGFloat
    let dismiss: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { v in
                        if v.translation.height > 0, abs(v.translation.height) > abs(v.translation.width), v.startLocation.y < 200 { pull = v.translation.height }
                    }
                    .onEnded { v in
                        if pull > 130 || (v.predictedEndTranslation.height > 400 && pull > 40) { dismiss() }
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { pull = 0 }
                    }
            )
        }
    }
}
