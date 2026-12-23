import SwiftUI
import AVFoundation
import UIKit

// MARK: Pochette animée « projetée », image par image (comme l'écran verrouillé d'iOS)

/// Une seule vidéo (un seul lecteur) affichée dans plusieurs calques :
/// la pochette, son bas flouté, et ses bords étirés vers le haut et vers le bas en traînées floues.
/// Les traînées suivent donc la vidéo à chaque image, au lieu d'une image fixe.
final class AMMotionStageView: UIView {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var url: URL?

    private let art = AVPlayerLayer()
    /// La pochette et son bas flouté, dont les bords haut et bas s'effacent pour se fondre dans les traînées.
    private let artBox = CALayer()
    private let artMask = CAGradientLayer()
    private let artBlurBox = CALayer()
    private let artBlur = AVPlayerLayer()
    private let artBlurMask = CAGradientLayer()
    private let bottomBox = CALayer()
    private let bottom = AVPlayerLayer()
    private let topBox = CALayer()
    private let topLayer = AVPlayerLayer()

    var size: CGFloat = 390 { didSet { setNeedsLayout() } }
    /// Hauteur / largeur de la vidéo : 1 pour une pochette carrée, 4/3 pour la version haute d'Apple Music.
    var aspect: CGFloat = 1 { didSet { if aspect != oldValue { blurSizes = (.zero, .zero); setNeedsLayout() } } }
    var top: CGFloat = 0 { didSet { setNeedsLayout() } }
    var below: CGFloat = 140 { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        for l in [art, artBlur, bottom, topLayer] {
            l.player = player
            l.videoGravity = .resizeAspectFill
        }
        topBox.masksToBounds = true
        bottomBox.masksToBounds = true
        topBox.addSublayer(topLayer)
        bottomBox.addSublayer(bottom)
        artBlurBox.addSublayer(artBlur)
        artBlurMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        artBlurMask.locations = [0.78, 0.93]
        Self.blur(topBox, 12)
        artMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        artBox.mask = artMask
        artBox.addSublayer(art)
        artBox.addSublayer(artBlurBox)
        layer.addSublayer(topBox)
        layer.addSublayer(bottomBox)
        layer.addSublayer(artBox)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var endObserver: NSObjectProtocol?

    func load(_ newURL: URL) {
        guard newURL != url else { return }
        url = newURL
        player.removeAllItems()
        looper = nil
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
        if newURL.isFileURL {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: newURL))
        } else {
            // Flux HLS d'Apple Music : boucle à la main (plus sûr qu'AVPlayerLooper avec un flux).
            let item = AVPlayerItem(url: newURL)
            item.preferredForwardBufferDuration = 4
            player.insert(item, after: nil)
            player.actionAtItemEnd = .none
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.player.seek(to: .zero)
                self?.player.play()
            }
        }
        player.play()
    }

    deinit { if let o = endObserver { NotificationCenter.default.removeObserver(o) } }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { player.pause() } else { player.play() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let x0 = (bounds.width - size) / 2
        let h = size * aspect
        // Recouvrement : les traînées démarrent sous la pochette (à 30 pt de son bord), et la pochette
        // s'efface sur ses derniers points : pas de ligne nette entre les deux.
        let lap: CGFloat = 30
        // La pochette s'efface sur ses `fade` derniers points ; les traînées commencent exactement là,
        // à partir de la même ligne : pas de creux ni de ligne entre les deux.
        let fade = lap * 1.6
        artBox.frame = CGRect(x: x0, y: top, width: size, height: h)
        art.frame = artBox.bounds
        artBlurBox.frame = artBox.bounds
        artBlur.frame = artBlurBox.bounds
        artBlurMask.frame = artBlurBox.bounds
        artMask.frame = artBox.bounds
        // Flou variable d'iOS (le même qu'Apple) : net en haut, de plus en plus flou vers le bas.
        applyVariableBlurs()
        let topFade = top > 1 ? lap / h : 0
        artMask.locations = [0, NSNumber(value: Double(topFade)), NSNumber(value: Double((h - fade) / h)), 1]

        // Bas : la vidéo étirée vers le bas à partir d'une ligne située `fade` pt au-dessus de son bord.
        let k = max(4, below / (0.02 * h))
        bottomBox.frame = CGRect(x: x0, y: top + h - fade, width: size, height: below + fade)
        bottom.transform = CATransform3DIdentity
        bottom.anchorPoint = CGPoint(x: 0.5, y: (h - fade) / h)
        bottom.bounds = CGRect(x: 0, y: 0, width: size, height: h)
        bottom.position = CGPoint(x: size / 2, y: 0)
        bottom.transform = CATransform3DMakeScale(1, k, 1)

        // Haut : pareil vers le haut, à partir d'une ligne 30 pt sous le bord haut.
        let kt = max(4, (top + lap) / (0.02 * h))
        topBox.isHidden = top < 1
        topBox.frame = CGRect(x: x0, y: 0, width: size, height: top + lap)
        topLayer.transform = CATransform3DIdentity
        topLayer.anchorPoint = CGPoint(x: 0.5, y: lap / h)
        topLayer.bounds = CGRect(x: 0, y: 0, width: size, height: h)
        topLayer.position = CGPoint(x: size / 2, y: top + lap)
        topLayer.transform = CATransform3DMakeScale(1, kt, 1)
        CATransaction.commit()
    }

    private var blurSizes: (CGSize, CGSize) = (.zero, .zero)

    private func applyVariableBlurs() {
        let artSize = artBlurBox.bounds.size, botSize = bottomBox.bounds.size
        guard artSize.width > 0, botSize.width > 0, (artSize, botSize) != blurSizes else { return }
        blurSizes = (artSize, botSize)
        // Version haute : flou à partir de 74 % (≈ 385 pt sur 520, mesuré sur Apple Music) ; carrée : 78 %.
        let s0: CGFloat = aspect > 1.1 ? 0.74 : 0.78
        if Self.variableBlur(artBlurBox, radius: 14, size: artSize, stops: [(0, 0), (s0, 0), (s0 + 0.12, 0.55), (1, 1)]) {
            artBlurBox.mask = nil
        } else {
            artBlurBox.mask = artBlurMask
            Self.blur(artBlurBox, 10)
        }
        if !Self.variableBlur(bottomBox, radius: 18, size: botSize, stops: [(0, 0.45), (0.25, 0.8), (1, 1)]) {
            Self.blur(bottomBox, 9)
        }
    }

    /// Le filtre « variableBlur » de Core Animation : le rayon suit l'opacité d'un masque en dégradé.
    @discardableResult
    private static func variableBlur(_ layer: CALayer, radius: CGFloat, size: CGSize, stops: [(CGFloat, CGFloat)]) -> Bool {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return false }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel),
              let f = cls.perform(sel, with: "variableBlur")?.takeUnretainedValue() as? NSObject else { return false }
        let w = max(1, Int(size.width / 4)), h = max(2, Int(size.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let mask = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
            let colors = stops.map { UIColor(white: 0, alpha: $0.1).cgColor } as CFArray
            let locs = stops.map { $0.0 }
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
        guard let cg = mask.cgImage else { return false }
        f.setValue(radius, forKey: "inputRadius")
        f.setValue(cg, forKey: "inputMaskImage")
        f.setValue(true, forKey: "inputNormalizeEdges")
        layer.setValue([f], forKey: "filters")
        return true
    }

    /// Flou gaussien sur un calque (filtre de Core Animation).
    private static func blur(_ layer: CALayer, _ radius: CGFloat) {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel),
              let f = cls.perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return }
        f.setValue(radius, forKey: "inputRadius")
        layer.setValue([f], forKey: "filters")
    }
}

struct AMMotionStage: UIViewRepresentable {
    let url: URL
    let size: CGFloat
    var aspect: CGFloat = 1
    let top: CGFloat
    let below: CGFloat

    func makeUIView(context: Context) -> AMMotionStageView {
        let v = AMMotionStageView()
        v.size = size; v.aspect = aspect; v.top = top; v.below = below
        v.load(url)
        return v
    }

    func updateUIView(_ v: AMMotionStageView, context: Context) {
        v.size = size; v.aspect = aspect; v.top = top; v.below = below
        v.load(url)
    }
}

// MARK: Fond en couleurs qui coulent (comme derrière les paroles d'Apple Music)

/// Les couleurs de la pochette, en dégradé maillé qui ondule lentement (iOS 18) ;
/// sur iOS 17, la pochette très floue qui tourne.
struct AMFlowingBackground: View {
    let track: Track?
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var beat: Beat?

    var body: some View {
        Group {
            if #available(iOS 18.0, *), let track {
                AMMesh(colors: AMFlowingBackground.colors(library.palette(for: track)), beat: beat, player: player)
            } else {
                AMArtBackground(track: track)
            }
        }
        // Le tempo du morceau (déjà calculé pour le Mix DJ) : le fond pulse sur chaque battement.
        .task(id: track?.id) {
            beat = nil
            guard let track else { return }
            let url = library.audioURL(track)
            let start = max(0, min(track.duration * 0.3, track.duration - 25))
            beat = await TempoAnalyzer.analyze(url: url, from: start, length: 20)
        }
    }

    /// 9 couleurs pour la grille 3 × 3, assombries comme dans Apple Music.
    static func colors(_ p: [Color]) -> [Color] {
        let base = p.isEmpty ? [Color(white: 0.2)] : p
        let dark = base.map { $0.mix(.black, 0.45) }
        let pick = [0, 1, 2, 1, 0, 2, 2, 0, 1]
        return pick.enumerated().map { i, k in
            let c = dark[k % dark.count]
            return i >= 6 ? c.mix(.black, 0.35) : c
        }
    }
}

@available(iOS 18.0, *)
struct AMMesh: View {
    let colors: [Color]
    var beat: Beat? = nil
    var player: Player? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = Float(ctx.date.timeIntervalSinceReferenceDate)
            // Impulsion sur le battement : monte d'un coup, retombe en ~0,35 s.
            let p = Float(pulse())
            let k: Float = 1 + 0.35 * p
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + 0.18 * sin(t * 0.21), 0], [1, 0],
                [0, 0.5 + 0.2 * sin(t * 0.17 + 1)],
                [0.5 + 0.25 * k * sin(t * 0.23 + 2), 0.5 + 0.22 * k * cos(t * 0.19)],
                [1, 0.5 + 0.2 * cos(t * 0.15 + 3)],
                [0, 1], [0.5 + 0.18 * cos(t * 0.2 + 4), 1], [1, 1]
            ], colors: colors, smoothsColors: true)
            .brightness(Double(0.07 * p))
            .saturation(1 + Double(0.25 * p))
        }
        .overlay(Color.black.opacity(0.12))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func pulse() -> Double {
        guard let beat, let player, player.isPlaying else { return 0 }
        let now = player.liveTime
        let since = (now - beat.phase).truncatingRemainder(dividingBy: beat.period)
        let x = since < 0 ? since + beat.period : since
        return exp(-x / 0.12)
    }
}
