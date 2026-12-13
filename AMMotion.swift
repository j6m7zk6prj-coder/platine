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
    private let artBlurBox = CALayer()
    private let artBlur = AVPlayerLayer()
    private let artBlurMask = CAGradientLayer()
    private let bottomBox = CALayer()
    private let bottom = AVPlayerLayer()
    private let topBox = CALayer()
    private let topLayer = AVPlayerLayer()

    var size: CGFloat = 390 { didSet { setNeedsLayout() } }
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
        artBlurBox.mask = artBlurMask
        artBlurMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        artBlurMask.locations = [0.72, 0.97]
        Self.blur(topBox, 12)
        Self.blur(bottomBox, 14)
        Self.blur(artBlurBox, 12)
        layer.addSublayer(topBox)
        layer.addSublayer(bottomBox)
        layer.addSublayer(art)
        layer.addSublayer(artBlurBox)
    }

    required init?(coder: NSCoder) { fatalError() }

    func load(_ newURL: URL) {
        guard newURL != url else { return }
        url = newURL
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: newURL))
        player.play()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { player.pause() } else { player.play() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let x0 = (bounds.width - size) / 2
        art.frame = CGRect(x: x0, y: top, width: size, height: size)
        artBlurBox.frame = art.frame
        artBlur.frame = artBlurBox.bounds
        artBlurMask.frame = artBlurBox.bounds
        // Bas : on retourne la vidéo et on l'étire ~16 fois depuis son bord bas, sur `below` pt.
        let k = max(4, below / (0.02 * size))
        bottomBox.frame = CGRect(x: x0, y: top + size - 1, width: size, height: below + 1)
        bottom.transform = CATransform3DIdentity
        bottom.anchorPoint = CGPoint(x: 0.5, y: 1)
        bottom.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        bottom.position = CGPoint(x: size / 2, y: 0)
        bottom.transform = CATransform3DMakeScale(1, -k, 1)
        // Haut : pareil, vers le haut, depuis le bord haut.
        let kt = max(4, top / (0.02 * size))
        topBox.isHidden = top < 1
        topBox.frame = CGRect(x: x0, y: 0, width: size, height: top + 1)
        topLayer.transform = CATransform3DIdentity
        topLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        topLayer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        topLayer.position = CGPoint(x: size / 2, y: top + 1)
        topLayer.transform = CATransform3DMakeScale(1, -kt, 1)
        CATransaction.commit()
    }

    /// Flou gaussien sur un calque (filtre de Core Animation).
    private static func blur(_ layer: CALayer, _ radius: CGFloat) {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel),
              let f = cls.perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return }
        f.setValue(radius, forKey: "inputRadius")
        f.setValue(true, forKey: "inputNormalizeEdges")
        layer.setValue([f], forKey: "filters")
    }
}

struct AMMotionStage: UIViewRepresentable {
    let url: URL
    let size: CGFloat
    let top: CGFloat
    let below: CGFloat

    func makeUIView(context: Context) -> AMMotionStageView {
        let v = AMMotionStageView()
        v.size = size; v.top = top; v.below = below
        v.load(url)
        return v
    }

    func updateUIView(_ v: AMMotionStageView, context: Context) {
        v.size = size; v.top = top; v.below = below
        v.load(url)
    }
}

// MARK: Fond en couleurs qui coulent (comme derrière les paroles d'Apple Music)

/// Les couleurs de la pochette, en dégradé maillé qui ondule lentement (iOS 18) ;
/// sur iOS 17, la pochette très floue qui tourne.
struct AMFlowingBackground: View {
    let track: Track?
    @Environment(Library.self) private var library

    var body: some View {
        if #available(iOS 18.0, *), let track {
            AMMesh(colors: AMFlowingBackground.colors(library.palette(for: track)))
        } else {
            AMArtBackground(track: track)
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
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = Float(ctx.date.timeIntervalSinceReferenceDate)
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + 0.18 * sin(t * 0.21), 0], [1, 0],
                [0, 0.5 + 0.2 * sin(t * 0.17 + 1)],
                [0.5 + 0.25 * sin(t * 0.23 + 2), 0.5 + 0.22 * cos(t * 0.19)],
                [1, 0.5 + 0.2 * cos(t * 0.15 + 3)],
                [0, 1], [0.5 + 0.18 * cos(t * 0.2 + 4), 1], [1, 1]
            ], colors: colors, smoothsColors: true)
        }
        .overlay(Color.black.opacity(0.12))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
