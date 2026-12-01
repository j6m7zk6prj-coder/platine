import AVFoundation
import Foundation
import Observation

/// Les instrumentaux et voix séparés, gardés sur l'iPhone : chaque morceau n'est préparé qu'une fois.
@MainActor
@Observable
final class StemStore {
    static let shared = StemStore()

    /// Avancement de la préparation (0 → 1) des morceaux en cours de séparation.
    private(set) var progress: [UUID: Double] = [:]
    /// Morceaux dont la séparation a échoué (on ne réessaie pas en boucle).
    private(set) var failed: Set<UUID> = []

    @ObservationIgnored private var queue: [(id: UUID, url: URL, key: String)] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private var waiters: [UUID: [CheckedContinuation<Bool, Never>]] = [:]

    nonisolated static let folder: URL = {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stems", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // Les séparations de l'ancien modèle (moins propres) sont effacées : elles seront refaites.
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !f.contains("-v2") {
            try? fm.removeItem(at: dir.appendingPathComponent(f))
        }
        return dir
    }()

    /// Clé d'un morceau : le nom de son fichier audio (il ne change jamais).
    nonisolated static func key(_ audioFile: String) -> String {
        // « v2 » : séparé avec le meilleur modèle (les anciennes versions sont refaites).
        (audioFile as NSString).deletingPathExtension + "-v2"
    }

    nonisolated static func urls(_ key: String) -> (instru: URL, voice: URL) {
        (folder.appendingPathComponent(key + "-instru.m4a"), folder.appendingPathComponent(key + "-voix.m4a"))
    }

    func stems(for t: Track) -> (instru: URL, voice: URL)? {
        let u = Self.urls(Self.key(t.audioFile))
        let fm = FileManager.default
        return fm.fileExists(atPath: u.instru.path) && fm.fileExists(atPath: u.voice.path) ? u : nil
    }

    func isPreparing(_ id: UUID) -> Bool { progress[id] != nil }

    /// Prépare l'instrumental d'un morceau (si besoin). Vrai quand il est prêt.
    @discardableResult
    func prepare(_ t: Track, audioURL: URL) async -> Bool {
        if stems(for: t) != nil { return true }
        if failed.contains(t.id) { return false }
        return await withCheckedContinuation { cont in
            waiters[t.id, default: []].append(cont)
            if progress[t.id] == nil {
                progress[t.id] = 0
                queue.append((t.id, audioURL, Self.key(t.audioFile)))
                pump()
            }
        }
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        failed.removeAll()
    }

    func storageBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func pump() {
        guard !running, !queue.isEmpty else { return }
        running = true
        let job = queue.removeFirst()
        Task {
            let ok = await Task.detached(priority: .userInitiated) {
                Self.run(url: job.url, key: job.key) { p in
                    Task { @MainActor in StemStore.shared.progress[job.id] = p }
                }
            }.value
            progress[job.id] = nil
            if !ok { failed.insert(job.id) }
            for w in waiters.removeValue(forKey: job.id) ?? [] { w.resume(returning: ok) }
            running = false
            pump()
        }
    }

    nonisolated(unsafe) private static var separator: StemSeparator?

    /// Le calcul lui-même, hors du fil principal.
    nonisolated private static func run(url: URL, key: String, report: @escaping (Double) -> Void) -> Bool {
        let fm = FileManager.default
        let final = urls(key)
        let tmpInstru = folder.appendingPathComponent(key + "-instru.tmp.m4a")
        let tmpVoice = folder.appendingPathComponent(key + "-voix.tmp.m4a")
        try? fm.removeItem(at: tmpInstru)
        try? fm.removeItem(at: tmpVoice)
        do {
            if separator == nil { separator = try StemSeparator.bundled() }
            guard let sep = separator else { return false }
            let (l, r) = try AudioLoader.stereo(url)
            let format = AVAudioFormat(standardFormatWithSampleRate: StemSeparator.sampleRate, channels: 2)!
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: StemSeparator.sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000
            ]
            try autoreleasepool {
                let instruFile = try AVAudioFile(forWriting: tmpInstru, settings: settings,
                                                 commonFormat: .pcmFormatFloat32, interleaved: false)
                let voiceFile = try AVAudioFile(forWriting: tmpVoice, settings: settings,
                                                commonFormat: .pcmFormatFloat32, interleaved: false)
                var offset = 0
                var lastReport = -1.0
                try sep.separate(left: l, right: r, progress: { p in
                    if p - lastReport >= 0.02 || p >= 1 { lastReport = p; report(p) }
                    return true
                }) { vl, vr in
                    let count = vl.count
                    guard let vBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                          let iBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
                    vBuf.frameLength = AVAudioFrameCount(count)
                    iBuf.frameLength = AVAudioFrameCount(count)
                    let v = vBuf.floatChannelData!, ins = iBuf.floatChannelData!
                    for i in 0..<count {
                        v[0][i] = vl[i]
                        v[1][i] = vr[i]
                        // L'instrumental : le morceau moins la voix.
                        ins[0][i] = l[offset + i] - vl[i]
                        ins[1][i] = r[offset + i] - vr[i]
                    }
                    offset += count
                    try voiceFile.write(from: vBuf)
                    try instruFile.write(from: iBuf)
                }
            }
            try? fm.removeItem(at: final.instru)
            try? fm.removeItem(at: final.voice)
            try fm.moveItem(at: tmpInstru, to: final.instru)
            try fm.moveItem(at: tmpVoice, to: final.voice)
            return true
        } catch {
            try? fm.removeItem(at: tmpInstru)
            try? fm.removeItem(at: tmpVoice)
            return false
        }
    }
}
