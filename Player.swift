import AVFoundation
import MediaPlayer
import Observation
import SwiftUI
import UIKit

/// Lecteur audio : file d'attente, fondus, vitesse, minuterie, écran verrouillé, AirPods.
@MainActor
@Observable
final class Player {
    enum RepeatMode: Int { case off, all, one }

    /// Ordre de lecture actuel (mélangé si l'aléatoire est actif).
    private(set) var queue: [UUID] = []
    private(set) var index: Int = 0
    /// Morceaux ajoutés avec « Lire ensuite » / « Lire plus tard ».
    private(set) var upNext: [UUID] = []
    private(set) var currentID: UUID?
    /// Intention de lecture (change tout de suite, même pendant un fondu).
    private(set) var isPlaying = false
    var currentTime: Double = 0
    private(set) var duration: Double = 0
    var isScrubbing = false
    private(set) var shuffle: Bool = UserDefaults.standard.bool(forKey: "shuffle")
    var repeatMode: RepeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeat")) ?? .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat") }
    }
    /// Effet d'écoute (slowed, sped up, réverbe…). Le fichier n'est jamais modifié.
    private(set) var effect: SoundEffect = SoundEffect(rawValue: UserDefaults.standard.string(forKey: "soundEffect") ?? "") ?? .original
    /// Intensité de la réverbe de l'effet (0,5 = réglage d'origine).
    private(set) var effectIntensity: Double = UserDefaults.standard.object(forKey: "effectIntensity") as? Double ?? 0.5
    @ObservationIgnored private var rateTask: Task<Void, Never>?

    /// Position exacte, lue à l'instant même (pour les animations image par image, comme les paroles).
    var liveTime: Double {
        if isScrubbing { return currentTime }
        let t = player.currentTime().seconds
        return t.isFinite ? t : currentTime
    }


    /// Vitesse réelle : ta vitesse habituelle × celle de l'effet.
    private var effectiveRate: Float { Float(settings.playbackSpeed * effect.rate) }

    func setEffect(_ newEffect: SoundEffect) {
        guard newEffect != effect else { return }
        let from = player.rate > 0 ? player.rate : effectiveRate
        effect = newEffect
        UserDefaults.standard.set(newEffect.rawValue, forKey: "soundEffect")
        SoundEffects.apply(newEffect, intensity: effectIntensity)
        player.currentItem?.audioTimePitchAlgorithm = newEffect.changesPitch ? .varispeed : .timeDomain
        glideRate(from: from)
        updateNowPlaying()
    }

    func setEffectIntensity(_ value: Double) {
        effectIntensity = min(1, max(0, value))
        UserDefaults.standard.set(effectIntensity, forKey: "effectIntensity")
        SoundEffects.apply(effect, intensity: effectIntensity)
    }

    /// La vitesse glisse en douceur vers la nouvelle valeur (comme un vinyle qui ralentit), sans à-coup.
    private func glideRate(from: Float) {
        let to = effectiveRate
        player.defaultRate = to
        rateTask?.cancel()
        guard isPlaying else { return }
        rateTask = Task { [weak self] in
            let steps = 14
            for i in 1...steps {
                guard let self, !Task.isCancelled, self.isPlaying else { return }
                let t = Float(i) / Float(steps)
                let eased = t * t * (3 - 2 * t)
                self.player.rate = from + (to - from) * eased
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }
    private(set) var sleepEndDate: Date?
    private(set) var sleepAtTrackEnd = false

    var sleepActive: Bool { sleepEndDate != nil || sleepAtTrackEnd }

    /// Ce qui sera joué ensuite, dans l'ordre.
    var upcomingInQueue: [Int] {
        index + 1 < queue.count ? Array((index + 1)..<queue.count) : []
    }

    private let library: Library
    private let settings: AppSettings
    /// La platine qui joue le morceau en cours. Pendant un mix, une deuxième platine (`fadingOut`)
    /// termine le morceau d'avant pendant que celle-ci lance le suivant.
    @ObservationIgnored private var player = AVPlayer()
    @ObservationIgnored private var fadingOut: AVPlayer?
    @ObservationIgnored private var mixTask: Task<Void, Never>?
    /// Vrai pendant qu'un mix DJ est en cours.
    private(set) var mixing = false
    /// Tempo de la fin de chaque morceau et du début du suivant (mix intelligent).
    @ObservationIgnored private var tailBeats: [UUID: Beat] = [:]
    @ObservationIgnored private var headBeats: [String: Beat] = [:]
    @ObservationIgnored private var analyzing: Set<String> = []

    // MARK: Chanter (comme Apple Music Sing)

    /// Mode karaoké : la voix est baissée (instrumental + un peu de voix, réglable).
    private(set) var singOn = false
    /// Volume de la voix en mode karaoké (0 = instrumental seul).
    private(set) var voiceLevel: Double = UserDefaults.standard.object(forKey: "voiceLevel") as? Double ?? 0.12
    /// Vrai quand le morceau en cours joue vraiment en version séparée.
    private(set) var singReady = false
    @ObservationIgnored private var voiceTrack: AVCompositionTrack?
    @ObservationIgnored private var instruTrack: AVCompositionTrack?

    func setSing(_ on: Bool) {
        guard on != singOn else { return }
        singOn = on
        rememberSing()
        if on, let id = currentID, let t = library.track(id), StemStore.shared.stems(for: t) != nil {
            library.message = voiceLevel < 0.01 ? "Instrumental seul" : "Voix baissée"
        } else if !on {
            library.message = "Voix normale"
        }
        if on {
            prepareSingForCurrent()
        } else if singReady {
            swapItemKeepingPosition()
        }
    }

    func setVoiceLevel(_ v: Double) {
        voiceLevel = min(1, max(0, v))
        UserDefaults.standard.set(voiceLevel, forKey: "voiceLevel")
        applyVoiceLevel()
        rememberSing()
    }

    /// Chaque son retient s'il a été écouté sans voix (et à quel niveau) : il repart pareil la fois d'après.
    @ObservationIgnored private var singMemory: [String: Double] =
        UserDefaults.standard.dictionary(forKey: "singMemory") as? [String: Double] ?? [:]

    private func rememberSing() {
        guard let id = currentID, let t = library.track(id) else { return }
        singMemory[t.audioFile] = singOn ? voiceLevel : nil
        UserDefaults.standard.set(singMemory, forKey: "singMemory")
    }

    /// Au chargement d'un son : s'il avait été écouté sans voix, on remet le mode Chanter.
    private func restoreSing(for track: Track) {
        guard let level = singMemory[track.audioFile] else { return }
        voiceLevel = level
        singOn = true
    }

    private func applyVoiceLevel() {
        guard singReady, let item = player.currentItem, let voiceTrack, let instruTrack else { return }
        item.audioMix = Self.karaokeMix(voice: voiceTrack, instru: instruTrack, level: Float(voiceLevel))
    }

    private static func karaokeMix(voice: AVCompositionTrack, instru: AVCompositionTrack, level: Float) -> AVAudioMix {
        let v = AVMutableAudioMixInputParameters(track: voice)
        v.setVolume(level, at: .zero)
        let i = AVMutableAudioMixInputParameters(track: instru)
        i.setVolume(1, at: .zero)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [v, i]
        return mix
    }

    /// Prépare l'instrumental du morceau en cours (puis du suivant), et bascule dès qu'il est prêt.
    private func prepareSingForCurrent() {
        guard singOn, let id = currentID, let t = library.track(id) else { return }
        if StemStore.shared.stems(for: t) != nil {
            if !singReady { swapItemKeepingPosition() }
            prepareSingForNext()
            return
        }
        let url = library.audioURL(t)
        if !StemStore.shared.isPreparing(id) { library.message = "Séparation de la voix… (environ 1 min)" }
        Task { [weak self] in
            let ok = await StemStore.shared.prepare(t, audioURL: url)
            guard let self else { return }
            if !ok, self.singOn, self.currentID == id { self.library.message = "Impossible de séparer la voix de ce son" }
            guard ok, self.singOn, self.currentID == id, !self.singReady else { return }
            self.library.message = self.voiceLevel < 0.01 ? "Instrumental prêt" : "Voix baissée"
            self.swapItemKeepingPosition()
            self.prepareSingForNext()
        }
    }

    private func prepareSingForNext() {
        guard singOn, let nextID = peekNext(), let n = library.track(nextID),
              StemStore.shared.stems(for: n) == nil else { return }
        let url = library.audioURL(n)
        Task { await StemStore.shared.prepare(n, audioURL: url) }
    }

    /// Le morceau à jouer : la version karaoké si elle est prête et demandée, sinon l'original.
    private func makeItem(_ track: Track) -> AVPlayerItem {
        if singOn, let stems = StemStore.shared.stems(for: track), let item = karaokeItem(stems) {
            singReady = true
            return item
        }
        singReady = false
        voiceTrack = nil
        instruTrack = nil
        // Temps exact (MP3 et FLAC) : sans ça, un saut dans le morceau tombe à côté et les paroles sont décalées.
        let item = AVPlayerItem(asset: AVURLAsset(url: library.audioURL(track),
                                                  options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        item.audioTimePitchAlgorithm = effect.changesPitch ? .varispeed : .timeDomain
        SoundEffects.attach(to: item)
        return item
    }

    private func karaokeItem(_ stems: (instru: URL, voice: URL)) -> AVPlayerItem? {
        let opts = [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        let instru = AVURLAsset(url: stems.instru, options: opts)
        let voice = AVURLAsset(url: stems.voice, options: opts)
        guard let it = instru.tracks(withMediaType: .audio).first,
              let vt = voice.tracks(withMediaType: .audio).first else { return nil }
        let comp = AVMutableComposition()
        guard let ci = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let cv = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        do {
            try ci.insertTimeRange(CMTimeRange(start: .zero, duration: instru.duration), of: it, at: .zero)
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: voice.duration), of: vt, at: .zero)
        } catch { return nil }
        let item = AVPlayerItem(asset: comp)
        item.audioTimePitchAlgorithm = effect.changesPitch ? .varispeed : .timeDomain
        item.audioMix = Self.karaokeMix(voice: cv, instru: ci, level: Float(voiceLevel))
        voiceTrack = cv
        instruTrack = ci
        return item
    }

    /// Change de version (karaoké ↔ original) sans perdre l'endroit où on en est.
    private func swapItemKeepingPosition() {
        guard let id = currentID, let t = library.track(id) else { return }
        endMix()
        let at = player.currentTime()
        let wasPlaying = isPlaying
        // Pendant le changement, le temps reste figé : les paroles ne sautent pas au début.
        currentTime = at.seconds.isFinite ? at.seconds : currentTime
        isScrubbing = true
        let item = makeItem(t)
        player.replaceCurrentItem(with: item)
        player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.isScrubbing = false }
        }
        if wasPlaying {
            player.volume = 0
            player.playImmediately(atRate: effectiveRate)
            manualFade = true
            fadeTask?.cancel()
            fadeTask = Task { [weak self] in
                guard let self else { return }
                await self.fade(to: 1, duration: 0.3)
                if !Task.isCancelled { self.manualFade = false }
            }
        }
    }
    @ObservationIgnored private var originalQueue: [UUID] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var manualFade = false
    @ObservationIgnored private var resumeAfterInterruption = false

    init(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
        player.automaticallyWaitsToMinimizeStalling = false
        player.defaultRate = Float(settings.playbackSpeed * effect.rate)
        SoundEffects.apply(effect, intensity: effectIntensity)
        configureSession()
        configureRemoteCommands()
        if !settings.lockScreenPlayer { applyLockScreenPlayer() }
        observe()
    }

    // MARK: Lancer la lecture

    /// Joue une liste de morceaux à partir de l'un d'eux.
    func play(ids: [UUID], startAt: UUID? = nil, shuffled: Bool? = nil) {
        guard !ids.isEmpty else { return }
        if let shuffled {
            shuffle = shuffled
            UserDefaults.standard.set(shuffled, forKey: "shuffle")
        }
        let start = startAt ?? (shuffle ? (ids.randomElement() ?? ids[0]) : ids[0])
        originalQueue = ids
        if shuffle {
            queue = [start] + ids.filter { $0 != start }.shuffled()
            index = 0
        } else {
            queue = ids
            index = ids.firstIndex(of: start) ?? 0
        }
        load(queue[index], autoplay: true)
    }

    func play(_ id: UUID) { play(ids: [id]) }

    func togglePlay() { isPlaying ? pause() : resume() }

    func resume() {
        if player.currentItem == nil {
            if let id = currentID { load(id, autoplay: true); return }
            play(ids: library.tracks.map(\.id))
            return
        }
        fadeTask?.cancel()
        startPlayback()
    }

    func pause(fade: Double = 0.22) {
        endMix()
        isPlaying = false
        updateNowPlaying()
        fadeTask?.cancel()
        manualFade = true
        fadeTask = Task { [weak self] in
            guard let self else { return }
            await self.fade(to: 0, duration: fade)
            if !Task.isCancelled {
                self.player.pause()
                self.manualFade = false
                self.updateNowPlaying()
            }
        }
    }

    func next() { advance(auto: false) }

    func previous() {
        if currentTime > 3 || queue.isEmpty { seek(to: 0); return }
        if index > 0 {
            index -= 1
        } else if repeatMode == .all {
            index = queue.count - 1
        } else {
            seek(to: 0)
            return
        }
        load(queue[index], autoplay: isPlaying)
    }

    func seek(to seconds: Double) {
        endMix()
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
    }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        UserDefaults.standard.set(on, forKey: "shuffle")
        guard let cur = currentID, !queue.isEmpty else { return }
        if on {
            originalQueue = queue
            let rest = queue.enumerated().filter { $0.offset != index }.map(\.element).shuffled()
            queue = [cur] + rest
            index = 0
        } else if !originalQueue.isEmpty {
            queue = originalQueue
            index = queue.firstIndex(of: cur) ?? 0
        }
    }

    func setSpeed(_ speed: Double) {
        settings.playbackSpeed = speed
        player.defaultRate = effectiveRate
        if isPlaying { player.rate = effectiveRate }
        updateNowPlaying()
    }

    // MARK: File d'attente

    func playNext(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if currentID == nil { play(ids: ids); return }
        upNext.insert(contentsOf: ids, at: 0)
        library.message = ids.count > 1 ? "\(ids.count) morceaux lus ensuite" : "Sera lu ensuite"
    }

    func playLater(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if currentID == nil { play(ids: ids); return }
        upNext.append(contentsOf: ids)
        library.message = ids.count > 1 ? "\(ids.count) morceaux ajoutés à la file" : "Ajouté à la file d’attente"
    }

    func removeUpNext(at offsets: IndexSet) { upNext.remove(atOffsets: offsets) }

    func moveUpNext(from: IndexSet, to: Int) { upNext.move(fromOffsets: from, toOffset: to) }

    func clearUpNext() { upNext.removeAll() }

    func playUpNext(at i: Int) {
        guard upNext.indices.contains(i) else { return }
        let id = upNext.remove(at: i)
        if queue.isEmpty {
            queue = [id]
            index = 0
        } else {
            queue.insert(id, at: index + 1)
            index += 1
        }
        load(id, autoplay: true)
    }

    func jump(toQueueIndex i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        load(queue[i], autoplay: true)
    }

    /// À appeler quand des morceaux sont retirés de la bibliothèque.
    func removed(_ ids: Set<UUID>) {
        upNext.removeAll { ids.contains($0) }
        originalQueue.removeAll { ids.contains($0) }
        if let id = currentID, ids.contains(id) {
            stopAll()
            return
        }
        queue.removeAll { ids.contains($0) }
        if let id = currentID { index = queue.firstIndex(of: id) ?? 0 }
    }

    func stopAll() {
        endMix()
        fadeTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        upNext = []
        originalQueue = []
        index = 0
        currentID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        updateNowPlaying()
    }

    /// Quitte la lecture : fondu de sortie, puis le mini-lecteur et l'écran verrouillé disparaissent,
    /// et les autres apps (Spotify, vidéos…) peuvent reprendre leur son.
    func quit() {
        sleepTask?.cancel()
        sleepEndDate = nil
        sleepAtTrackEnd = false
        isPlaying = false
        fadeTask?.cancel()
        manualFade = true
        fadeTask = Task { [weak self] in
            guard let self else { return }
            if self.player.rate > 0 { await self.fade(to: 0, duration: 0.25) }
            if Task.isCancelled { return }
            self.stopAll()
            self.manualFade = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Minuterie de sommeil

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepAtTrackEnd = false
        sleepEndDate = nil
        guard let minutes, minutes > 0 else { return }
        sleepEndDate = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.sleepEndDate = nil
            if self.isPlaying { self.pause(fade: 4) }
        }
        library.message = "Arrêt dans \(minutes) min"
    }

    func setSleepAtTrackEnd() {
        sleepTask?.cancel()
        sleepEndDate = nil
        sleepAtTrackEnd = true
        library.message = "Arrêt à la fin du morceau"
    }

    // MARK: Chargement et fondus

    private func load(_ id: UUID, autoplay: Bool) {
        guard let track = library.track(id) else {
            // Morceau supprimé : on passe au suivant.
            if let i = queue.firstIndex(of: id) {
                queue.remove(at: i)
                if i <= index && index > 0 { index -= 1 }
            }
            if queue.indices.contains(index) { load(queue[index], autoplay: autoplay) } else { stopAll() }
            return
        }
        endMix()
        let fadeOut = isPlaying && player.rate > 0
        fadeTask?.cancel()
        currentID = id
        duration = track.duration
        manualFade = true
        fadeTask = Task { [weak self] in
            guard let self else { return }
            if fadeOut { await self.fade(to: 0, duration: 0.18) }
            if Task.isCancelled { return }
            self.restoreSing(for: track)
            let item = self.makeItem(track)
            self.player.replaceCurrentItem(with: item)
            self.warmUpcomingLockArtwork()
            self.prepareBeats()
            self.prepareSingForCurrent()
            self.currentTime = 0
            if autoplay {
                self.library.recordPlay(id)
                self.startPlayback()
            } else {
                self.isPlaying = false
                self.player.pause()
                self.manualFade = false
            }
            self.updateNowPlaying()
            if let d = try? await item.asset.load(.duration), d.seconds.isFinite, d.seconds > 0, self.currentID == id {
                self.duration = d.seconds
                self.updateNowPlaying()
            }
        }
    }

    private func startPlayback() {
        isPlaying = true
        try? AVAudioSession.sharedInstance().setActive(true)
        player.volume = 0
        player.defaultRate = effectiveRate
        player.play()
        updateNowPlaying()
        manualFade = true
        fadeTask = Task { [weak self] in
            guard let self else { return }
            await self.fade(to: 1, duration: 0.35)
            if !Task.isCancelled { self.manualFade = false }
        }
    }

    private func fade(to target: Float, duration: Double) async {
        let start = player.volume
        let steps = max(8, Int(duration * 40))
        for i in 1...steps {
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: UInt64(duration / Double(steps) * 1_000_000_000))
            player.volume = start + (target - start) * Float(i) / Float(steps)
        }
    }

    /// Baisse le son à la fin d'un morceau et le remonte au début du suivant.
    private func applyTransitionFade() {
        guard !manualFade, isPlaying else { return }
        if settings.mixMode == .mix { checkMix(); return }
        guard settings.mixMode == .fade, duration > 0 else {
            if player.volume != 1 { player.volume = 1 }
            return
        }
        let f = max(1, settings.fadeDuration)
        var v: Float = 1
        if duration > f * 2.5 {
            let remaining = duration - currentTime
            if remaining < f {
                v = Float(max(0, remaining / f))
            } else if currentTime < f / 2 {
                v = Float(max(0.05, currentTime / (f / 2)))
            }
        }
        player.volume = v
    }

    private func advance(auto: Bool) {
        guard step(auto: auto) else { return }
        load(queue[index], autoplay: auto ? true : isPlaying)
    }

    /// Passe au morceau suivant dans la file (sans le charger). Faux si la lecture doit s'arrêter.
    private func step(auto: Bool) -> Bool {
        guard !queue.isEmpty || !upNext.isEmpty else { return false }
        if !upNext.isEmpty {
            let id = upNext.removeFirst()
            if queue.isEmpty {
                queue = [id]
                index = 0
            } else {
                queue.insert(id, at: min(index + 1, queue.count))
                index += 1
            }
        } else if index + 1 < queue.count {
            index += 1
        } else if repeatMode == .all {
            index = 0
        } else if auto {
            isPlaying = false
            player.pause()
            seek(to: 0)
            updateNowPlaying()
            return false
        } else {
            index = 0
        }
        return true
    }

    /// Le morceau qui viendra après celui-ci, sans rien changer.
    private func peekNext() -> UUID? {
        if let id = upNext.first { return id }
        if index + 1 < queue.count { return queue[index + 1] }
        if repeatMode == .all, !queue.isEmpty { return queue[0] }
        return nil
    }

    // MARK: Mix DJ

    /// Lance le mix quand la fin du morceau approche.
    private func checkMix() {
        // Le tempo se mesure à mi-morceau, bien avant le mix.
        if currentTime > 5, currentTime < 6 { prepareBeats() }
        guard !mixing, !manualFade, isPlaying, !isScrubbing, duration > 0,
              repeatMode != .one, !sleepAtTrackEnd else { return }
        let length = max(1, settings.fadeDuration)
        // Un morceau trop court pour mixer s'enchaîne normalement.
        guard duration > length * 2.5 else { return }
        let remaining = duration - currentTime
        guard remaining <= length, remaining > 0.3 else { return }
        guard let nextID = peekNext(), let next = library.track(nextID),
              let current = currentID.flatMap({ library.track($0) }) else { return }
        // Deux morceaux d'un même album : seulement si tu l'as autorisé.
        if !settings.mixInAlbum, !current.album.isEmpty, current.albumKey == next.albumKey { return }
        startMix(length: remaining)
    }

    private func entryPoint(for track: Track, length: Double) -> Double {
        settings.mixEntry > 0 && track.duration > settings.mixEntry + length * 3 ? settings.mixEntry : 0
    }

    /// Mesure à l'avance le tempo de la fin de ce morceau et du début du suivant.
    private func prepareBeats() {
        guard settings.mixMode == .mix, settings.mixSync, let id = currentID, let t = library.track(id) else { return }
        let length = max(1, settings.fadeDuration)
        if tailBeats[id] == nil, !analyzing.contains("tail" + id.uuidString), t.duration > 30 {
            analyzing.insert("tail" + id.uuidString)
            let url = library.audioURL(t), dur = t.duration
            Task { [weak self] in
                let beat = await TempoAnalyzer.analyze(url: url, from: dur - 45, length: 45)
                guard let self else { return }
                self.analyzing.remove("tail" + id.uuidString)
                if let beat { self.tailBeats[id] = beat }
            }
        }
        if let nextID = peekNext(), let n = library.track(nextID), n.duration > 30 {
            let entry = entryPoint(for: n, length: length)
            let key = nextID.uuidString + "@\(Int(entry))"
            if headBeats[key] == nil, !analyzing.contains(key) {
                analyzing.insert(key)
                let url = library.audioURL(n)
                Task { [weak self] in
                    let beat = await TempoAnalyzer.analyze(url: url, from: entry, length: 30)
                    guard let self else { return }
                    self.analyzing.remove(key)
                    if let beat { self.headBeats[key] = beat }
                }
            }
        }
    }

    /// Le réglage du mix calé : vitesse du suivant, instant de départ (fin du morceau actuel)
    /// et position de départ (début du suivant), chacun sur un battement.
    private func syncPlan(outgoing: AVPlayer, current: UUID, next: Track, entry: Double)
        -> (ratio: Double, startOut: Double, startIn: Double)? {
        guard settings.mixSync, let out = tailBeats[current],
              let inc = headBeats[next.id.uuidString + "@\(Int(entry))"] else { return nil }
        var ratio = out.bpm / inc.bpm
        while ratio > 1.4 { ratio /= 2 }
        while ratio < 0.71 { ratio *= 2 }
        // Trop différents : on ne déforme pas le morceau, mix simple.
        guard abs(ratio - 1) <= 0.08 else { return nil }
        let now = outgoing.currentTime().seconds
        guard now.isFinite else { return nil }
        let startOut = out.next(after: now + 0.25)
        let startIn = inc.next(after: entry)
        guard duration - startOut > 1 else { return nil }
        return (ratio, startOut, startIn)
    }

    private func startMix(length: Double) {
        guard step(auto: true), let track = library.track(queue[index]) else { return }
        let id = track.id
        mixing = true
        manualFade = true
        fadeTask?.cancel()

        // L'ancienne platine continue seule la fin du morceau.
        let fadingOutID = currentID
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        let outgoing = player
        fadingOut = outgoing

        // La nouvelle platine prend le morceau suivant.
        let deck = AVPlayer()
        deck.automaticallyWaitsToMinimizeStalling = false
        restoreSing(for: track)
        let item = makeItem(track)
        deck.replaceCurrentItem(with: item)
        let entry = entryPoint(for: track, length: length)
        let outgoingID = fadingOutID
        deck.volume = 0
        deck.defaultRate = effectiveRate
        var length = length
        var wait = 0.0
        var ratio = 1.0
        if let outgoingID, let plan = syncPlan(outgoing: outgoing, current: outgoingID, next: track, entry: entry) {
            // Mix calé : le suivant prend le tempo de l'autre et démarre pile sur un battement des deux.
            ratio = plan.ratio
            let outRate = Double(max(outgoing.rate, 0.01))
            wait = (plan.startOut - outgoing.currentTime().seconds) / outRate
            length = (duration - plan.startOut) / outRate
            let host = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: wait, preferredTimescale: 1_000_000_000))
            deck.setRate(effectiveRate * Float(ratio), time: CMTime(seconds: plan.startIn, preferredTimescale: 44_100), atHostTime: host)
        } else {
            if entry > 0 { deck.seek(to: CMTime(seconds: entry, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            deck.play()
        }
        player = deck
        attachTimeObserver()

        currentID = id
        duration = track.duration
        currentTime = entry
        library.recordPlay(id)
        prepareBeats()
        prepareSingForCurrent()
        warmUpcomingLockArtwork()
        updateNowPlaying()

        let curve = settings.mixCurve
        let brake = settings.mixBrake
        let startRate = outgoing.rate
        let target = effectiveRate
        mixTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            let steps = max(20, Int(length * 30))
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(length / Double(steps) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                let v = curve.volumes(Double(i) / Double(steps))
                outgoing.volume = Float(v.out)
                deck.volume = Float(v.in)
                // Freinage : le morceau qui part ralentit doucement, comme un vinyle.
                if brake, startRate > 0 { outgoing.rate = startRate * Float(1 - 0.25 * Double(i) / Double(steps)) }
                _ = self
            }
            guard let self, !Task.isCancelled else { return }
            self.endMix()
            // Le morceau reprend doucement son propre tempo, maintenant qu'il est seul.
            if ratio != 1 {
                let from = target * Float(ratio)
                for i in 1...40 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, self.player === deck, self.isPlaying else { break }
                    let p = Float(i) / 40
                    deck.rate = from + (target - from) * p * p * (3 - 2 * p)
                }
            }
            if let d = try? await item.asset.load(.duration), d.seconds.isFinite, d.seconds > 0, self.currentID == id {
                self.duration = d.seconds
                self.updateNowPlaying()
            }
        }
    }

    /// Termine le mix tout de suite : l'ancien morceau s'arrête, le nouveau joue à plein volume.
    private func endMix() {
        guard mixing || fadingOut != nil else { return }
        mixTask?.cancel()
        mixTask = nil
        fadingOut?.pause()
        fadingOut?.replaceCurrentItem(with: nil)
        fadingOut = nil
        mixing = false
        manualFade = false
        if isPlaying { player.volume = 1 }
    }

    private func trackEnded() {
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            isPlaying = false
            player.pause()
            seek(to: 0)
            updateNowPlaying()
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            player.play()
            return
        }
        advance(auto: true)
    }

    // MARK: Système

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        // Lecteur caché : en mode « mélange », iOS n'affiche pas de lecteur sur l'écran verrouillé.
        try? session.setCategory(.playback, mode: .default, options: settings.lockScreenPlayer ? [] : [.mixWithOthers])
        try? session.setActive(true)
    }

    /// Affiche ou cache le lecteur de l'écran verrouillé (réglage), tout de suite.
    func applyLockScreenPlayer() {
        let show = settings.lockScreenPlayer
        let c = MPRemoteCommandCenter.shared()
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand,
                        c.previousTrackCommand, c.changePlaybackPositionCommand, c.likeCommand] {
            command.isEnabled = show
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: show ? [] : [.mixWithOthers])
        if show {
            UIApplication.shared.beginReceivingRemoteControlEvents()
        } else {
            UIApplication.shared.endReceivingRemoteControlEvents()
        }
        updateNowPlaying()
    }

    private func attachTimeObserver() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.seconds.isFinite else { return }
                if !self.isScrubbing { self.currentTime = time.seconds }
                self.applyTransitionFade()
            }
        }
    }

    private func observe() {
        attachTimeObserver()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let item, item === self.player.currentItem else { return }
                self.trackEnded()
            }
        })

        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                guard let self, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
                if type == .began {
                    self.resumeAfterInterruption = self.isPlaying
                    self.isPlaying = false
                    self.updateNowPlaying()
                } else if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume), self.resumeAfterInterruption {
                    self.resume()
                }
            }
        })

        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                // Écouteurs débranchés ou AirPods retirés : pause, comme Musique.
                guard let self, self.settings.pauseOnDisconnect else { return }
                if AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, self.isPlaying {
                    self.pause()
                }
            }
        })
    }

    private func configureRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        // Bouton « favori » de l'écran verrouillé (l'étoile, quand iOS l'affiche).
        c.likeCommand.isEnabled = true
        c.likeCommand.localizedTitle = "Ajouter aux favoris"
        c.likeCommand.localizedShortTitle = "Favori"
        c.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let id = self.currentID else { return }
                self.library.toggleFavorite(id)
                self.updateNowPlaying()
            }
            return .success
        }
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = e.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    /// Prépare dès maintenant la pochette animée du morceau en cours et des suivants.
    func warmUpcomingLockArtwork() {
        guard settings.lockScreenAnimation else { return }
        // Le morceau en cours d'abord, puis les six suivants : tout est prêt avant que tu verrouilles
        // (iOS interdit de préparer la vidéo une fois l'iPhone verrouillé).
        if let id = currentID, let t = library.track(id), let m = library.motion(t) {
            LockScreenArtwork.shared.warm(source: m.url, kind: m.kind)
        }
        for i in upcomingInQueue.prefix(6) {
            guard let t = library.track(queue[i]), let m = library.motion(t) else { continue }
            LockScreenArtwork.shared.warm(source: m.url, kind: m.kind)
        }
    }

    /// Met à jour l'écran verrouillé, le Centre de contrôle et la Dynamic Island.
    func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard settings.lockScreenPlayer else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        guard let id = currentID, let t = library.track(id) else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        let elapsed = player.currentTime().seconds
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.displayArtist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed.isFinite ? elapsed : 0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(effectiveRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(effectiveRate)
        ]
        info[MPMediaItemPropertyIsExplicit] = t.explicit
        MPRemoteCommandCenter.shared().likeCommand.isActive = t.isFavorite
        let still = library.image(for: t)
        if let img = still {
            info[MPMediaItemPropertyArtwork] = Player.makeArtwork(img)
        }
        // Pochette animée (vidéo ou GIF) en plein écran sur l'écran verrouillé.
        if settings.lockScreenAnimation, let m = library.motion(t) {
            let lock = LockScreenArtwork.shared
            lock.onReady = { [weak self] in self?.updateNowPlaying() }
            for (key, value) in lock.entries(source: m.url, kind: m.kind, preview: still) {
                info[key] = value
            }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    /// Hors du MainActor : le système demande l'image depuis un autre fil.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
