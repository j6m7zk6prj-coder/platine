import AVFoundation
import Accelerate

/// Le tempo d'un passage de morceau : battements par minute, et l'instant d'un battement (pour se caler dessus).
struct Beat: Sendable {
    let bpm: Double
    /// Un instant (en secondes dans le morceau) qui tombe pile sur un battement.
    let phase: Double
    var period: Double { 60 / bpm }

    /// Le premier battement à partir d'un instant donné.
    func next(after t: Double) -> Double {
        phase + (((t - phase) / period).rounded(.up)) * period
    }
}

/// Trouve le tempo d'un passage : on écoute les attaques (coups de batterie, notes) et on cherche
/// l'écart qui revient le plus souvent entre elles, puis l'endroit exact où tombent les battements.
enum TempoAnalyzer {
    private static let rate = 11_025.0
    private static let hop = 128

    static func analyze(url: URL, from start: Double, length: Double) async -> Beat? {
        await Task.detached(priority: .utility) { () -> Beat? in
            guard let samples = read(url: url, from: max(0, start), length: length), samples.count > Int(rate * 8) else { return nil }
            return detect(samples, offset: max(0, start))
        }.value
    }

    /// Le son en mono, à 11 kHz : largement assez pour entendre le rythme.
    private static func read(url: URL, from start: Double, length: Double) -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: length, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var out: [Float] = []
        out.reserveCapacity(Int(rate * length))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
            }
            out.append(contentsOf: chunk)
        }
        return reader.status == .failed ? nil : out
    }

    private static func detect(_ x: [Float], offset: Double) -> Beat? {
        let frames = x.count / hop
        guard frames > 200 else { return nil }
        // 1. Les attaques : hausse soudaine d'énergie (sur le signal « dérivé », qui fait ressortir les coups).
        var energy = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var e: Float = 0
            let base = f * hop
            for i in max(1, base)..<(base + hop) {
                let d = x[i] - x[i - 1]
                e += d * d
            }
            energy[f] = log(1 + 1000 * e)
        }
        var onset = [Float](repeating: 0, count: frames)
        for f in 1..<frames { onset[f] = max(0, energy[f] - energy[f - 1]) }
        var mean: Float = 0
        vDSP_meanv(onset, 1, &mean, vDSP_Length(frames))
        var shifted = [Float](repeating: 0, count: frames)
        var neg = -mean
        vDSP_vsadd(onset, 1, &neg, &shifted, 1, vDSP_Length(frames))

        // 2. L'écart entre battements : autocorrélation, entre 70 et 180 BPM, en préférant ~120.
        let hopSec = Double(hop) / rate
        let minLag = Int((60 / 180) / hopSec), maxLag = Int((60 / 70) / hopSec) + 1
        guard maxLag < frames / 2 else { return nil }
        var ac = [Double](repeating: 0, count: maxLag + 2)
        for lag in max(1, minLag - 1)...(maxLag + 1) {
            var s: Float = 0
            vDSP_dotpr(shifted, 1, Array(shifted[lag...]), 1, &s, vDSP_Length(frames - lag))
            ac[lag] = Double(s) / Double(frames - lag)
        }
        var best = minLag, bestScore = -Double.infinity
        for lag in minLag...maxLag {
            let bpm = 60 / (Double(lag) * hopSec)
            let w = exp(-0.5 * pow(log2(bpm / 120) / 0.7, 2))
            let score = ac[lag] * w
            if score > bestScore { bestScore = score; best = lag }
        }
        guard bestScore > 0 else { return nil }
        // Précision au-delà d'une case : interpolation sur les voisins.
        let a = ac[best - 1], b = ac[best], c = ac[best + 1]
        let denom = a - 2 * b + c
        let shift = denom != 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / denom)) : 0
        let period = (Double(best) + shift)            // en cases
        let bpm = 60 / (period * hopSec)

        // 3. Où tombent les battements : le décalage qui récolte le plus d'attaques.
        var bestPhase = 0.0, phaseScore = -Float.infinity
        let steps = Int(period.rounded(.up))
        for o in 0..<steps {
            var s: Float = 0
            var k = Double(o)
            while Int(k) < frames {
                let i = Int(k)
                s += onset[i] + 0.5 * (i + 1 < frames ? onset[i + 1] : 0)
                k += period
            }
            if s > phaseScore { phaseScore = s; bestPhase = Double(o) }
        }
        return Beat(bpm: bpm, phase: offset + bestPhase * hopSec)
    }
}
