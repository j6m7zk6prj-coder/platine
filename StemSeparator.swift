import Accelerate
import AVFoundation
import CoreML
import Foundation

/// Sépare la voix et l'instrumental d'un morceau, sur l'iPhone, avec un réseau de neurones
/// (MDX-Net « UVR 9482 », licence MIT) — le même genre de technique qu'Apple Music Sing.
///
/// Le son est découpé en tranches d'environ 6 secondes. Chaque tranche passe en spectre (STFT),
/// le modèle y retrouve la voix, on revient au son (iSTFT), et l'instrumental = morceau − voix.
final class StemSeparator {
    static let sampleRate = 44_100.0
    static let nFFT = 4096
    static let hop = 1024
    static let dimF = 2048
    static let dimT = 256
    static let chunk = hop * (dimT - 1)
    static let trim = nFFT / 2
    static let gen = chunk - 2 * trim

    private let model: MLModel
    private let fft: FFTSetup
    private let log2n = vDSP_Length(12)
    private let window: [Float]
    /// Somme des fenêtres au carré (pour l'iSTFT), identique pour chaque tranche.
    private let envelope: [Float]

    init(modelURL: URL) throws {
        let config = MLModelConfiguration()
        // Puce neuronale et processeur : marche aussi quand l'écran est verrouillé (pas le GPU).
        config.computeUnits = .cpuAndNeuralEngine
        let compiled = modelURL.pathExtension == "mlmodelc" ? modelURL : try MLModel.compileModel(at: modelURL)
        model = try MLModel(contentsOf: compiled, configuration: config)
        guard let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else {
            throw NSError(domain: "Platine", code: 1)
        }
        fft = setup
        let n = Self.nFFT
        window = (0..<n).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(n)) }
        var env = [Float](repeating: 0, count: n + Self.hop * (Self.dimT - 1))
        for t in 0..<Self.dimT {
            for i in 0..<n { env[t * Self.hop + i] += window[i] * window[i] }
        }
        envelope = env
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    /// Le modèle fourni avec l'app.
    static func bundled() throws -> StemSeparator {
        if let url = Bundle.main.url(forResource: "UVR_MDXNET_9482", withExtension: "mlmodelc") {
            return try StemSeparator(modelURL: url)
        }
        throw NSError(domain: "Platine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Modèle de séparation absent"])
    }

    /// Sépare un morceau (stéréo, 44,1 kHz). `emit` reçoit la voix au fur et à mesure, dans l'ordre.
    func separate(left: [Float], right: [Float],
                  progress: (Double) -> Bool,
                  emit: (_ voiceL: [Float], _ voiceR: [Float]) throws -> Void) throws {
        let n = left.count
        let pad = Self.gen - n % Self.gen
        let total = Self.trim + n + pad + Self.trim
        var padL = [Float](repeating: 0, count: total)
        var padR = [Float](repeating: 0, count: total)
        padL.replaceSubrange(Self.trim..<(Self.trim + n), with: left)
        padR.replaceSubrange(Self.trim..<(Self.trim + n), with: right)

        let input = try MLMultiArray(shape: [1, 4, NSNumber(value: Self.dimF), NSNumber(value: Self.dimT)], dataType: .float16)
        var written = 0
        var start = 0
        let steps = (n + pad) / Self.gen
        var step = 0
        while start < n + pad {
            guard progress(Double(step) / Double(max(1, steps))) else { throw CancellationError() }
            let wl = Array(padL[start..<(start + Self.chunk)])
            let wr = Array(padR[start..<(start + Self.chunk)])
            stft(wl, into: input, plane: 0)
            stft(wr, into: input, plane: 2)
            let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": input]))
            guard let y = out.featureValue(for: "output")?.multiArrayValue
                    ?? out.featureNames.first.flatMap({ out.featureValue(for: $0)?.multiArrayValue }) else {
                throw NSError(domain: "Platine", code: 3)
            }
            var vl = istft(y, plane: 0)
            var vr = istft(y, plane: 2)
            // On garde le milieu de la tranche (les bords sont moins fiables).
            vl = Array(vl[Self.trim..<(Self.chunk - Self.trim)])
            vr = Array(vr[Self.trim..<(Self.chunk - Self.trim)])
            let keep = min(Self.gen, n - written)
            if keep > 0 {
                try emit(Array(vl[0..<keep]), Array(vr[0..<keep]))
                written += keep
            }
            start += Self.gen
            step += 1
        }
        _ = progress(1)
    }

    // MARK: Spectre

    /// STFT d'une tranche (fenêtre de Hann, centrée avec reflet, sans normalisation), rangée dans
    /// deux plans du tableau d'entrée : partie réelle puis imaginaire.
    private func stft(_ x: [Float], into array: MLMultiArray, plane: Int) {
        let n = Self.nFFT, half = n / 2
        // Reflet aux deux bouts (comme numpy/torch « reflect »).
        var p = [Float](repeating: 0, count: x.count + n)
        for i in 0..<half { p[i] = x[half - i] }
        p.replaceSubrange(half..<(half + x.count), with: x)
        for i in 0..<half { p[half + x.count + i] = x[x.count - 2 - i] }

        let ptr = array.dataPointer.bindMemory(to: Float16.self, capacity: array.count)
        let s = array.strides.map(\.intValue)
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half)
        var im = [Float](repeating: 0, count: half)
        for t in 0..<Self.dimT {
            let base = t * Self.hop
            p.withUnsafeBufferPointer { src in
                vDSP_vmul(src.baseAddress! + base, 1, window, 1, &frame, 1, vDSP_Length(n))
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBytes { raw in
                        vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }
            // vDSP rend 2× la transformée ; la case 0 contient aussi la fréquence de Nyquist (ignorée ici).
            for k in 0..<Self.dimF {
                let r = re[k] * 0.5
                let i = k == 0 ? 0 : im[k] * 0.5
                ptr[plane * s[1] + k * s[2] + t * s[3]] = Float16(r)
                ptr[(plane + 1) * s[1] + k * s[2] + t * s[3]] = Float16(i)
            }
        }
    }

    /// Retour au son pour un canal (deux plans de la sortie du modèle), longueur `chunk`.
    private func istft(_ y: MLMultiArray, plane: Int) -> [Float] {
        let n = Self.nFFT, half = n / 2
        let s = y.strides.map(\.intValue)
        let isHalf = y.dataType == .float16
        let p16 = isHalf ? y.dataPointer.bindMemory(to: Float16.self, capacity: y.count) : nil
        let p32 = isHalf ? nil : y.dataPointer.bindMemory(to: Float.self, capacity: y.count)
        func value(_ c: Int, _ k: Int, _ t: Int) -> Float {
            let idx = c * s[1] + k * s[2] + t * s[3]
            return p16.map { Float($0[idx]) } ?? p32![idx]
        }
        var out = [Float](repeating: 0, count: n + Self.hop * (Self.dimT - 1))
        var re = [Float](repeating: 0, count: half)
        var im = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: n)
        let scale = 1 / Float(n)
        for t in 0..<Self.dimT {
            for k in 0..<Self.dimF {
                re[k] = value(plane, k, t)
                im[k] = k == 0 ? 0 : value(plane + 1, k, t)
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                    frame.withUnsafeMutableBytes { raw in
                        vDSP_ztoc(&split, 1, raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half))
                    }
                }
            }
            let base = t * Self.hop
            for i in 0..<n { out[base + i] += frame[i] * scale * window[i] }
        }
        // Division par l'enveloppe, puis on retire le centrage.
        var res = [Float](repeating: 0, count: Self.chunk)
        for i in 0..<Self.chunk {
            let j = i + half
            res[i] = out[j] / max(envelope[j], 1e-8)
        }
        return res
    }
}

/// Lecture d'un fichier audio en stéréo 44,1 kHz (conversion si besoin).
enum AudioLoader {
    static func stereo(_ url: URL) throws -> (left: [Float], right: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(standardFormatWithSampleRate: StemSeparator.sampleRate, channels: 2)!
        let src = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: frames) else { throw NSError(domain: "Platine", code: 4) }
        try file.read(into: inBuf)
        var buf = inBuf
        if src.sampleRate != target.sampleRate || src.channelCount != 2 {
            guard let conv = AVAudioConverter(from: src, to: target) else { throw NSError(domain: "Platine", code: 5) }
            let cap = AVAudioFrameCount(Double(frames) * target.sampleRate / src.sampleRate) + 4096
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { throw NSError(domain: "Platine", code: 6) }
            var done = false
            var err: NSError?
            conv.convert(to: outBuf, error: &err) { _, status in
                if done { status.pointee = .endOfStream; return nil }
                done = true
                status.pointee = .haveData
                return inBuf
            }
            if let err { throw err }
            buf = outBuf
        }
        let count = Int(buf.frameLength)
        let chans = Int(buf.format.channelCount)
        guard let data = buf.floatChannelData else { throw NSError(domain: "Platine", code: 7) }
        let l = Array(UnsafeBufferPointer(start: data[0], count: count))
        let r = chans > 1 ? Array(UnsafeBufferPointer(start: data[1], count: count)) : l
        return (l, r)
    }
}
