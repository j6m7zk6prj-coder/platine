import SwiftUI
import AVFoundation
import UIKit

// MARK: Fond fluide d'AMLL (Apple Music-like Lyrics), porté en Swift + Metal
//
// Reprend exactement la recette du moteur de fond d'AMLL (bg-render/mesh-renderer) :
// - la pochette réduite à 32 × 32 ;
// - contraste 0,4 → saturation 3 → contraste 1,7 → luminosité 0,75 ;
// - flou en boîte de rayon 2, 4 passes ;
// - déformée par la grille 5 × 5 « portrait » d'AMLL, qui tourne de 2 rad toutes les 10 s ;
// - zoom et rotation en plus avec le volume des basses (u_volume = basses / 10) ;
// - vignette 0,6 → 1, fondu de 0,5 s d'une pochette à l'autre.

enum AMLLTexture {
    private static var cache: [String: UIImage] = [:]

    static func make(from image: UIImage, key: String) -> UIImage? {
        if let c = cache[key] { return c }
        guard let cg = image.cgImage else { return nil }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        func clamp(_ v: Double) -> Double { min(255, max(0, v)) }
        for i in stride(from: 0, to: px.count, by: 4) {
            var r = Double(px[i]), g = Double(px[i + 1]), b = Double(px[i + 2])
            // contraste 0,4
            r = (r - 128) * 0.4 + 128; g = (g - 128) * 0.4 + 128; b = (b - 128) * 0.4 + 128
            // saturation 3
            let gray = r * 0.3 + g * 0.59 + b * 0.11
            r = gray * -2 + r * 3; g = gray * -2 + g * 3; b = gray * -2 + b * 3
            // contraste 1,7
            r = (r - 128) * 1.7 + 128; g = (g - 128) * 1.7 + 128; b = (b - 128) * 1.7 + 128
            // luminosité 0,75
            px[i] = UInt8(clamp(r * 0.75)); px[i + 1] = UInt8(clamp(g * 0.75)); px[i + 2] = UInt8(clamp(b * 0.75))
            px[i + 3] = 255
        }
        boxBlur(&px, n, radius: 2, passes: 4)

        guard let ctx2 = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let out = ctx2.makeImage() else { return nil }
        let img = UIImage(cgImage: out)
        if cache.count > 40 { cache.removeAll() }
        cache[key] = img
        return img
    }

    private static func boxBlur(_ px: inout [UInt8], _ n: Int, radius: Int, passes: Int) {
        var buf = px.map { Double($0) }
        var tmp = buf
        let div = Double(radius * 2 + 1)
        for _ in 0..<passes {
            for y in 0..<n {
                for x in 0..<n {
                    for c in 0..<3 {
                        var s = 0.0
                        for k in -radius...radius { s += buf[(y * n + min(n - 1, max(0, x + k))) * 4 + c] }
                        tmp[(y * n + x) * 4 + c] = s / div
                    }
                }
            }
            for y in 0..<n {
                for x in 0..<n {
                    for c in 0..<3 {
                        var s = 0.0
                        for k in -radius...radius { s += tmp[(min(n - 1, max(0, y + k)) * n + x) * 4 + c] }
                        buf[(y * n + x) * 4 + c] = s / div
                    }
                }
            }
        }
        for i in 0..<px.count where i % 4 != 3 { px[i] = UInt8(min(255, max(0, buf[i].rounded()))) }
    }

    /// La grille 5 × 5 « portrait » d'AMLL (cp-presets.ts), convertie en décalages d'UV.
    static let grid: [Float] = {
        let pts: [(Int, Int, Double, Double)] = [
            (0, 0, -1, -1), (1, 0, -0.5, -1), (2, 0, 0, -1), (3, 0, 0.5, -1), (4, 0, 1, -1),
            (0, 1, -1, -0.5), (1, 1, -0.5, -0.5), (2, 1, -0.0052029684413368305, -0.6131420587090777),
            (3, 1, 0.5884227308309977, -0.3990805107556692), (4, 1, 1, -0.5),
            (0, 2, -1, 0), (1, 2, -0.4210024670505933, -0.11895058380429502),
            (2, 2, -0.1019613423315412, -0.023812118047224606), (3, 2, 0.40275125660925437, -0.06345314544600389), (4, 2, 1, 0),
            (0, 3, -1, 0.5), (1, 3, 0.06801958477287173, 0.5205913248960121),
            (2, 3, 0.21446469120128908, 0.29331610114301043), (3, 3, 0.5, 0.5), (4, 3, 1, 0.5),
            (0, 4, -1, 1), (1, 4, -0.31378372841550195, 1), (2, 4, 0.26153633255328046, 1), (3, 4, 0.5, 1), (4, 4, 1, 1),
        ]
        var g = [Float](repeating: 0, count: 50)
        for (cx, cy, x, y) in pts {
            let u = (x + 1) / 2, v = (y + 1) / 2
            let gu = Double(cx) / 4, gv = Double(cy) / 4
            let k = (cy * 5 + cx) * 2
            g[k] = Float(u - gu); g[k + 1] = Float(v - gv)
        }
        return g
    }()
}

/// Le volume des basses du morceau, calculé une fois (30 valeurs par seconde), pour faire « respirer » le fond.
final class AMLLBass: @unchecked Sendable {
    let values: [Float]
    let rate: Double = 30

    init(values: [Float]) { self.values = values }

    /// Volume façon AMLL (basses / 10) : environ 0 à 0,08.
    func volume(at t: Double) -> Float {
        guard !values.isEmpty, t.isFinite else { return 0 }
        let x = max(0, t * rate)
        let i = Int(x)
        guard i + 1 < values.count else { return values.last ?? 0 }
        let f = Float(x - Double(i))
        return values[i] * (1 - f) + values[i + 1] * f
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [URL: AMLLBass] = [:]

    static func analyze(url: URL) async -> AMLLBass? {
        lock.lock(); let c = cache[url]; lock.unlock()
        if let c { return c }
        let result = await Task.detached(priority: .utility) { () -> AMLLBass? in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let sr = 8000.0
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: sr, AVNumberOfChannelsKey: 1,
            ])
            guard reader.canAdd(out) else { return nil }
            reader.add(out)
            guard reader.startReading() else { return nil }
            // Passe-bas à ~140 Hz (deux pôles), puis énergie par tranche de 1/30 s.
            let a = Float(exp(-2 * Double.pi * 140 / sr))
            var l1: Float = 0, l2: Float = 0, acc: Float = 0, count = 0
            let win = Int(sr / 30)
            var rms: [Float] = []
            while let sb = out.copyNextSampleBuffer() {
                guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
                var len = 0
                var ptr: UnsafeMutablePointer<CChar>?
                guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr,
                      let ptr else { continue }
                let n = len / 4
                ptr.withMemoryRebound(to: Float.self, capacity: n) { f in
                    for i in 0..<n {
                        l1 = a * l1 + (1 - a) * f[i]
                        l2 = a * l2 + (1 - a) * l1
                        acc += l2 * l2
                        count += 1
                        if count == win { rms.append(sqrt(acc / Float(win))); acc = 0; count = 0 }
                    }
                }
            }
            guard rms.count > 30 else { return nil }
            let sorted = rms.sorted()
            let lo = sorted[Int(Double(sorted.count) * 0.2)]
            let hi = max(sorted[Int(Double(sorted.count) * 0.97)], lo + 1e-5)
            // Montée rapide, descente plus douce, comme un vumètre.
            var v: Float = 0
            let values = rms.map { r -> Float in
                let x = min(1, max(0, (r - lo) / (hi - lo)))
                let target = pow(x, 1.6)
                v += (target - v) * (target > v ? 0.6 : 0.18)
                return v * 0.075
            }
            return AMLLBass(values: values)
        }.value
        if let result { lock.lock(); cache[url] = result; lock.unlock() }
        return result
    }
}

struct AMLLFluidBackground: View {
    let track: Track?
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var bass: AMLLBass?
    @State private var start = Date()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                if let track, let tex = texture(track) {
                    layer(tex, size: g.size)
                        .id(track.id)
                        .transition(.opacity.animation(.easeInOut(duration: 0.5)))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .task(id: track?.id) {
            bass = nil
            guard let track else { return }
            bass = await AMLLBass.analyze(url: library.audioURL(track))
        }
    }

    private func texture(_ t: Track) -> UIImage? {
        guard let img = library.thumbnail(for: t) ?? library.image(for: t) else { return nil }
        return AMLLTexture.make(from: img, key: t.albumKey + (t.customArtwork ?? "") + (t.embeddedArtwork ?? ""))
    }

    private func layer(_ tex: UIImage, size: CGSize) -> some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            let vol = bass?.volume(at: player.liveTime) ?? 0
            let angle = Float((t / 10 + Double(vol)) * 2)
            Image(uiImage: tex)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
                .layerEffect(ShaderLibrary.amllFluid(.float2(size), .float(angle), .float(vol), .floatArray(AMLLTexture.grid)),
                             maxSampleOffset: size)
        }
    }
}
