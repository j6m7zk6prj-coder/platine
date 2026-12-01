import Accelerate
import AVFoundation
import CoreML
import Foundation

/// Sépare la voix et l'instrumental d'un morceau, sur l'iPhone, avec un réseau de neurones
/// (MDX-Net « UVR Inst HQ 3 », licence MIT) — le même genre de technique qu'Apple Music Sing.
///
/// Le son est découpé en tranches d'environ 6 secondes. Chaque tranche passe en spectre (STFT),
/// le modèle y retrouve la voix, on revient au son (iSTFT), et l'instrumental = morceau − voix.
final class StemSeparator {
    static let sampleRate = 44_100.0
    static let hop = 1024
    static let dimT = 256
    static let chunk = hop * (dimT - 1)

    /// Le modèle utilisé dans l'app : il rend directement l'instrumental.
    static let modelName = "UVR-MDX-NET-Inst_HQ_3"

    let nFFT: Int
    let dimF: Int
    let trim: Int
    let gen: Int
    /// Vrai si le modèle rend la voix ; faux s'il rend l'instrumental.
    let outputIsVoice: Bool
    /// Deux passages (le son, puis le son inversé) dont on garde la moyenne : moins de grésillements.
    let denoise: Bool

    private let model: MLModel
    private let forward: vDSP_DFT_Setup
    private let inverse: vDSP_DFT_Setup
    private let window: [Float]
    /// Somme des fenêtres au carré (pour l'iSTFT), identique pour chaque tranche.
    private let envelope: [Float]

    init(modelURL: URL, nFFT: Int = 6144, outputIsVoice: Bool = false, denoise: Bool = true) throws {
        self.nFFT = nFFT
        dimF = nFFT / 2
        trim = nFFT / 2
        gen = Self.chunk - nFFT
        self.outputIsVoice = outputIsVoice
        self.denoise = denoise
        let config = MLModelConfiguration()
        // Puce neuronale et processeur : marche aussi quand l'écran est verrouillé (pas le GPU).
        config.computeUnits = .cpuAndNeuralEngine
        let compiled = modelURL.pathExtension == "mlmodelc" ? modelURL : try MLModel.compileModel(at: modelURL)
        model = try MLModel(contentsOf: compiled, configuration: config)
        guard let f = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(nFFT), .FORWARD),
              let i = vDSP_DFT_zrop_CreateSetup(f, vDSP_Length(nFFT), .INVERSE) else {
            throw NSError(domain: "Platine", code: 1)
        }
        forward = f
        inverse = i
        let n = nFFT
        window = (0..<n).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(n)) }
        var env = [Float](repeating: 0, count: n + Self.hop * (Self.dimT - 1))
        for t in 0..<Self.dimT {
            for i in 0..<n { env[t * Self.hop + i] += window[i] * window[i] }
        }
        envelope = env
    }

    deinit {
        vDSP_DFT_DestroySetup(forward)
        vDSP_DFT_DestroySetup(inverse)
    }

    /// Le modèle fourni avec l'app.
    static func bundled() throws -> StemSeparator {
        if let url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") {
            return try StemSeparator(modelURL: url)
        }
        throw NSError(domain: "Platine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Modèle de séparation absent"])
    }

    /// Sépare un morceau (stéréo, 44,1 kHz). `emit` reçoit la voix au fur et à mesure, dans l'ordre
    /// (si le modèle rend l'instrumental, la voix = morceau − instrumental).
    func separate(left: [Float], right: [Float],
                  progress: (Double) -> Bool,
                  emit: (_ voiceL: [Float], _ voiceR: [Float]) throws -> Void) throws {
        let n = left.count
        let pad = gen - n % gen
        let total = trim + n + pad + trim
        var padL = [Float](repeating: 0, count: total)
        var padR = [Float](repeating: 0, count: total)
        padL.replaceSubrange(trim..<(trim + n), with: left)
        padR.replaceSubrange(trim..<(trim + n), with: right)

        let input = try MLMultiArray(shape: [1, 4, NSNumber(value: dimF), NSNumber(value: Self.dimT)], dataType: .float16)
        let flipped = try MLMultiArray(shape: [1, 4, NSNumber(value: dimF), NSNumber(value: Self.dimT)], dataType: .float16)
        var written = 0
        var start = 0
        let steps = (n + pad) / gen
        var step = 0
        while start < n + pad {
            guard progress(Double(step) / Double(max(1, steps))) else { throw CancellationError() }
            let wl = Array(padL[start..<(start + Self.chunk)])
            let wr = Array(padR[start..<(start + Self.chunk)])
            stft(wl, into: input, plane: 0)
            stft(wr, into: input, plane: 2)
            let y = try predict(input)
            var yNeg: MLMultiArray?
            if denoise {
                // Le même passage avec le son inversé : les grésillements du modèle s'annulent à la moyenne.
                let a = input.dataPointer.bindMemory(to: Float16.self, capacity: input.count)
                let b = flipped.dataPointer.bindMemory(to: Float16.self, capacity: flipped.count)
                for i in 0..<input.count { b[i] = -a[i] }
                yNeg = try predict(flipped)
            }
            var vl = istft(y, minus: yNeg, plane: 0)
            var vr = istft(y, minus: yNeg, plane: 2)
            // On garde le milieu de la tranche (les bords sont moins fiables).
            vl = Array(vl[trim..<(Self.chunk - trim)])
            vr = Array(vr[trim..<(Self.chunk - trim)])
            let keep = min(gen, n - written)
            if keep > 0 {
                if !outputIsVoice {
                    // Le modèle a rendu l'instrumental : la voix est ce qui reste.
                    for i in 0..<keep {
                        vl[i] = left[written + i] - vl[i]
                        vr[i] = right[written + i] - vr[i]
                    }
                }
                try emit(Array(vl[0..<keep]), Array(vr[0..<keep]))
                written += keep
            }
            start += gen
            step += 1
        }
        _ = progress(1)
    }

    private func predict(_ x: MLMultiArray) throws -> MLMultiArray {
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": x]))
        guard let y = out.featureValue(for: "output")?.multiArrayValue
                ?? out.featureNames.first.flatMap({ out.featureValue(for: $0)?.multiArrayValue }) else {
            throw NSError(domain: "Platine", code: 3)
        }
        return y
    }

    // MARK: Spectre

    /// STFT d'une tranche (fenêtre de Hann, centrée avec reflet, sans normalisation), rangée dans
    /// deux plans du tableau d'entrée : partie réelle puis imaginaire.
    private func stft(_ x: [Float], into array: MLMultiArray, plane: Int) {
        let n = nFFT, half = n / 2
        var even = [Float](repeating: 0, count: half)
        var odd = [Float](repeating: 0, count: half)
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
            for i in 0..<half {
                even[i] = frame[2 * i]
                odd[i] = frame[2 * i + 1]
            }
            vDSP_DFT_Execute(forward, even, odd, &re, &im)
            // vDSP rend 2× la transformée ; la case 0 contient aussi la fréquence de Nyquist (ignorée ici).
            for k in 0..<dimF {
                let r = re[k] * 0.5
                let i = k == 0 ? 0 : im[k] * 0.5
                ptr[plane * s[1] + k * s[2] + t * s[3]] = Float16(r)
                ptr[(plane + 1) * s[1] + k * s[2] + t * s[3]] = Float16(i)
            }
        }
    }

    /// Retour au son pour un canal (deux plans de la sortie du modèle), longueur `chunk`.
    private func istft(_ y: MLMultiArray, minus yNeg: MLMultiArray?, plane: Int) -> [Float] {
        let n = nFFT, half = n / 2
        let s = y.strides.map(\.intValue)
        let isHalf = y.dataType == .float16
        let p16 = isHalf ? y.dataPointer.bindMemory(to: Float16.self, capacity: y.count) : nil
        let p32 = isHalf ? nil : y.dataPointer.bindMemory(to: Float.self, capacity: y.count)
        func raw(_ c: Int, _ k: Int, _ t: Int) -> Float {
            let idx = c * s[1] + k * s[2] + t * s[3]
            return p16.map { Float($0[idx]) } ?? p32![idx]
        }
        let s2 = yNeg?.strides.map(\.intValue) ?? s
        let n16 = yNeg.flatMap { $0.dataType == .float16 ? $0.dataPointer.bindMemory(to: Float16.self, capacity: $0.count) : nil }
        let n32 = yNeg.flatMap { $0.dataType == .float16 ? nil : $0.dataPointer.bindMemory(to: Float.self, capacity: $0.count) }
        func value(_ c: Int, _ k: Int, _ t: Int) -> Float {
            guard yNeg != nil else { return raw(c, k, t) }
            let idx = c * s2[1] + k * s2[2] + t * s2[3]
            let neg = n16.map { Float($0[idx]) } ?? n32![idx]
            return 0.5 * (raw(c, k, t) - neg)
        }
        var outEven = [Float](repeating: 0, count: n / 2)
        var outOdd = [Float](repeating: 0, count: n / 2)
        var out = [Float](repeating: 0, count: n + Self.hop * (Self.dimT - 1))
        var re = [Float](repeating: 0, count: half)
        var im = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: n)
        let scale = 1 / Float(n)
        for t in 0..<Self.dimT {
            for k in 0..<dimF {
                re[k] = value(plane, k, t)
                im[k] = k == 0 ? 0 : value(plane + 1, k, t)
            }
            vDSP_DFT_Execute(inverse, re, im, &outEven, &outOdd)
            for i in 0..<half {
                frame[2 * i] = outEven[i]
                frame[2 * i + 1] = outOdd[i]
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
