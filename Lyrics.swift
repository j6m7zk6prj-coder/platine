import Foundation
import UniformTypeIdentifiers

/// Une ligne de paroles synchronisées.
struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
    /// Mots synchronisés un par un (paroles « mot par mot », TTML ou LRC enrichi). Vide : ligne entière.
    var words: [LyricWord] = []
    /// Fin de la ligne, si le fichier la donne.
    var end: Double? = nil
    /// Deuxième voix d'un duo : alignée à droite, comme dans Apple Music.
    var duet = false
    /// Chœurs (voix de fond), affichés plus petits sous la ligne.
    var background: [LyricWord] = []
    var isInterlude: Bool { text.isEmpty }
}

/// Un mot (ou une syllabe) avec son début et sa fin.
struct LyricWord: Equatable {
    let text: String
    let start: Double
    let end: Double
}

extension UTType {
    /// Fichier de paroles synchronisées (.lrc).
    static let lrc = UTType(filenameExtension: "lrc") ?? .plainText
}

/// Lit le format LRC : « [01:23.45]Texte de la ligne ».
enum LyricsParser {
    private static let timeTag = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#, options: .caseInsensitive)

    /// Vrai si le texte contient des repères de temps.
    static func isSynced(_ raw: String) -> Bool {
        if TTMLParser.looksLikeTTML(raw) { return true }
        let ns = raw as NSString
        return timeTag.numberOfMatches(in: raw, range: NSRange(location: 0, length: min(ns.length, 4000))) >= 2
    }

    /// Renvoie les lignes triées par temps, ou nil si ce ne sont pas des paroles synchronisées.
    static func parse(_ raw: String) -> [LyricLine]? {
        if TTMLParser.looksLikeTTML(raw) { return TTMLParser.parse(raw) }
        var offset = 0.0
        var entries: [(Double, String)] = []
        var wordMap: [String: [LyricWord]] = [:]

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)

            if let m = offsetTag.firstMatch(in: line, range: range), let ms = Double(ns.substring(with: m.range(at: 1))) {
                offset = ms / 1000
                continue
            }

            let matches = timeTag.matches(in: line, range: range)
            guard let last = matches.last else { continue }
            var text = ns.substring(from: last.range.location + last.range.length)
            // Repères par mot (LRC enrichi) : on garde le temps de chaque mot.
            let words = Self.enhancedWords(text)
            text = text.replacingOccurrences(of: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#, with: "", options: .regularExpression)
            text = text.trimmingCharacters(in: .whitespaces)

            for m in matches {
                guard let minutes = Double(ns.substring(with: m.range(at: 1))),
                      let seconds = Double(ns.substring(with: m.range(at: 2))) else { continue }
                var fraction = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let digits = ns.substring(with: m.range(at: 3))
                    fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                }
                let t = minutes * 60 + seconds + fraction
                entries.append((t, text))
                if !words.isEmpty { wordMap["\(t)|\(text)"] = words }
            }
        }

        guard entries.count >= 2 else { return nil }
        entries.sort { $0.0 < $1.0 }

        // Intro instrumentale : des points d'attente avant la première ligne.
        if let first = entries.first, first.0 > 4, !first.1.isEmpty {
            entries.insert((0, ""), at: 0)
        }

        // Fusionne les lignes vides qui se suivent.
        var cleaned: [(Double, String)] = []
        for e in entries {
            if e.1.isEmpty, let last = cleaned.last, last.1.isEmpty { continue }
            cleaned.append(e)
        }

        return cleaned.enumerated().map { i, e in
            let w = (wordMap["\(e.0)|\(e.1)"] ?? []).map {
                LyricWord(text: $0.text, start: max(0, $0.start - offset), end: max(0, $0.end - offset))
            }
            return LyricLine(id: i, time: max(0, e.0 - offset), text: e.1, words: w, end: w.last?.end)
        }
    }

    private static let wordTag = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#)

    /// « <00:12.10>Je <00:12.40>suis <00:12.90> » → mots avec leurs temps (le dernier repère ferme le dernier mot).
    static func enhancedWords(_ text: String) -> [LyricWord] {
        let ns = text as NSString
        let ms = wordTag.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard ms.count >= 2 || (ms.count == 1 && ms[0].range.location == 0) else { return [] }
        func time(_ m: NSTextCheckingResult) -> Double {
            let mi = Double(ns.substring(with: m.range(at: 1))) ?? 0
            let se = Double(ns.substring(with: m.range(at: 2))) ?? 0
            var fr = 0.0
            if m.range(at: 3).location != NSNotFound {
                let d = ns.substring(with: m.range(at: 3)); fr = (Double(d) ?? 0) / pow(10, Double(d.count))
            }
            return mi * 60 + se + fr
        }
        var out: [LyricWord] = []
        for (k, m) in ms.enumerated() {
            let from = m.range.location + m.range.length
            let to = k + 1 < ms.count ? ms[k + 1].range.location : ns.length
            let w = ns.substring(with: NSRange(location: from, length: max(0, to - from)))
            guard !w.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let s = time(m)
            let e = k + 1 < ms.count ? time(ms[k + 1]) : s + 0.6
            out.append(LyricWord(text: w, start: s, end: max(e, s + 0.05)))
        }
        return out
    }
}

/// Paroles TTML (le format d'Apple Music et de la base AMLL TTML DB) : mot par mot, duos, chœurs.
enum TTMLParser {
    static func looksLikeTTML(_ raw: String) -> Bool {
        raw.prefix(600).contains("<tt") && raw.contains("<p")
    }

    /// « 1:02.345 », « 62.345 », « 0:01:02.345 » ou « 62.3s » → secondes.
    static func time(_ s: String?) -> Double? {
        guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasSuffix("s") { s.removeLast() }
        let parts = s.split(separator: ":").map { Double($0) ?? 0 }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    static func parse(_ raw: String) -> [LyricLine]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        guard p.parse() || !d.lines.isEmpty else { return nil }
        var lines = d.lines.sorted { $0.time < $1.time }
        guard !lines.isEmpty else { return nil }
        // Intro instrumentale : des points d'attente.
        if let f = lines.first, f.time > 4 { lines.insert(LyricLine(id: 0, time: 0, text: ""), at: 0) }
        // Longues pauses entre deux lignes : des points d'attente aussi.
        var out: [LyricLine] = []
        for (i, l) in lines.enumerated() {
            out.append(l)
            if i + 1 < lines.count, let e = l.end, lines[i + 1].time - e > 6, !l.isInterlude {
                out.append(LyricLine(id: 0, time: e + 0.3, text: ""))
            }
        }
        return out.enumerated().map { i, l in
            LyricLine(id: i, time: l.time, text: l.text, words: l.words, end: l.end, duet: l.duet, background: l.background)
        }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var lines: [LyricLine] = []
        private var inP = false
        private var pBegin = 0.0, pEnd = 0.0, duet = false
        private var words: [LyricWord] = [], bg: [LyricWord] = []
        private var spanStack: [(begin: Double?, end: Double?, bg: Bool, text: String)] = []
        private var agents: [String: String] = [:]
        private var loose = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            switch local {
            case "agent":
                if let id = a["xml:id"] { agents[id] = a["type"] ?? "person" }
            case "p":
                inP = true
                pBegin = TTMLParser.time(a["begin"]) ?? 0
                pEnd = TTMLParser.time(a["end"]) ?? pBegin
                let agent = a["ttm:agent"] ?? ""
                duet = agent == "v2" || agent == "v2000"
                words = []; bg = []; loose = ""
            case "span" where inP:
                let isBG = a["ttm:role"] == "x-bg" || (spanStack.last?.bg ?? false)
                spanStack.append((TTMLParser.time(a["begin"]), TTMLParser.time(a["end"]), isBG, ""))
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inP else { return }
            if spanStack.isEmpty {
                // Espace entre deux mots : on l'accroche au mot précédent.
                if string.contains(" "), let last = words.popLast() {
                    words.append(LyricWord(text: last.text + " ", start: last.start, end: last.end))
                } else { loose += string }
            } else {
                spanStack[spanStack.count - 1].text += string
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if local == "span", inP, let s = spanStack.popLast() {
                if let b = s.begin, !s.text.isEmpty {
                    let w = LyricWord(text: s.text, start: b, end: s.end ?? b + 0.3)
                    if s.bg { bg.append(w) } else { words.append(w) }
                } else if !s.text.isEmpty, !spanStack.isEmpty {
                    spanStack[spanStack.count - 1].text += s.text
                }
            } else if local == "p", inP {
                inP = false
                var ws = words
                if ws.isEmpty, !loose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ws = [LyricWord(text: loose.trimmingCharacters(in: .whitespacesAndNewlines), start: pBegin, end: pEnd)]
                }
                let text = ws.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                let bgClean = bg.map { LyricWord(text: $0.text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""),
                                                 start: $0.start, end: $0.end) }
                lines.append(LyricLine(id: lines.count, time: ws.first?.start ?? pBegin, text: text, words: ws,
                                       end: max(pEnd, ws.last?.end ?? pEnd), duet: duet, background: bgClean))
            }
        }
    }

}

extension LyricsParser {
    /// Paroles sans les repères de temps (pour la recherche et l'affichage simple).
    static func plainText(_ raw: String) -> String {
        guard isSynced(raw), let lines = parse(raw) else { return raw }
        return lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Titre et artiste écrits dans un fichier LRC ([ti:…] et [ar:…]).
    static func tags(_ raw: String) -> (title: String?, artist: String?) {
        func value(_ key: String) -> String? {
            guard let r = raw.range(of: #"\["# + key + #":([^\]]*)\]"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let tag = raw[r]
            guard let colon = tag.firstIndex(of: ":") else { return nil }
            let v = tag[tag.index(after: colon)..<tag.index(before: tag.endIndex)].trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        return (value("ti"), value("ar"))
    }
}

/// Recherche de paroles sur LRCLIB, une base libre et gratuite, uniquement quand tu la demandes.
enum LyricsService {
    private struct Result: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    static func search(title: String, artist: String, duration: Double) async -> String? {
        // Variantes : tel quel, puis titre nettoyé (« (feat. …) », « [Clip] »…) et artiste principal seulement.
        let cleanTitle = clean(title)
        let mainArtist = Self.mainArtist(artist)
        var tries = [(title, artist)]
        if cleanTitle != title || mainArtist != artist { tries.append((cleanTitle, mainArtist)) }

        for (t, a) in tries {
            if let exact = await exact(title: t, artist: a, duration: duration) { return exact }
        }
        var results: [Result] = []
        for (t, a) in tries {
            results += await query(title: t, artist: a) ?? []
        }
        // Dernier essai : recherche libre (artiste et titre ensemble).
        if results.isEmpty {
            results += await free("\(mainArtist) \(cleanTitle)") ?? []
        }
        let t = norm(cleanTitle), a = norm(mainArtist)
        func gap(_ r: Result) -> Double { duration > 0 ? abs((r.duration ?? 0) - duration) : 0 }
        func titleOK(_ r: Result) -> Bool { matches(norm(r.trackName ?? ""), t) }
        func artistOK(_ r: Result) -> Bool { a.isEmpty || matches(norm(r.artistName ?? ""), a) }
        // Comme les anciennes versions, on trouve presque toujours quelque chose, mais jamais une autre chanson :
        // même titre et même artiste, ou (titre écrit autrement) même artiste et exactement la même durée.
        let usable = results.filter { r in
            guard !(r.instrumental ?? false),
                  !(r.syncedLyrics ?? "").isEmpty || !(r.plainLyrics ?? "").isEmpty else { return false }
            return (titleOK(r) && artistOK(r)) || (artistOK(r) && !a.isEmpty && duration > 0 && gap(r) <= 2)
        }
        func score(_ r: Result) -> Double {
            var s = 0.0
            if !(r.syncedLyrics ?? "").isEmpty { s += 10 }
            let g = gap(r)
            if g < 2 { s += 6 } else if g < 6 { s += 3 } else if g > 20 { s -= 8 }
            if titleOK(r) { s += 4 }
            return s
        }
        // Paroles synchronisées : jusqu'à 10 s d'écart de durée (au-delà, c'est une autre version et ce serait décalé).
        let synced = usable
            .filter { !($0.syncedLyrics ?? "").isEmpty && gap($0) <= 10 }
            .max { score($0) < score($1) }
        if let s = synced?.syncedLyrics { return s }
        return usable.max { score($0) < score($1) }.flatMap { r in
            (r.plainLyrics ?? "").isEmpty ? nil : r.plainLyrics
        }
    }

    /// Le titre sans « (feat. …) », « [Clip officiel] », « - Remastered »…
    static func clean(_ title: String) -> String {
        var t = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        for sep in [" feat.", " feat ", " ft.", " ft ", " - "] {
            if let r = t.range(of: sep, options: .caseInsensitive) { t = String(t[..<r.lowerBound]) }
        }
        let out = t.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? title : out
    }

    /// Le premier artiste (« Werenoi, Ninho » → « Werenoi »).
    static func mainArtist(_ artist: String) -> String {
        var a = artist
        for sep in [",", " & ", " x ", " X ", " feat", " ft.", ";", "/"] {
            if let r = a.range(of: sep) { a = String(a[..<r.lowerBound]) }
        }
        let out = a.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? artist : out
    }

    private static func free(_ q: String) async -> [Result]? {
        guard var c = URLComponents(string: "https://lrclib.net/api/search") else { return nil }
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        guard let url = c.url, let data = await fetch(url) else { return nil }
        return try? JSONDecoder().decode([Result].self, from: data)
    }

    /// Recherche exacte de LRCLIB (titre, artiste et durée) : la plus fiable.
    private static func exact(title: String, artist: String, duration: Double) async -> String? {
        guard !artist.isEmpty, duration > 0,
              var c = URLComponents(string: "https://lrclib.net/api/get") else { return nil }
        c.queryItems = [URLQueryItem(name: "track_name", value: title),
                        URLQueryItem(name: "artist_name", value: artist),
                        URLQueryItem(name: "duration", value: String(Int(duration.rounded())))]
        guard let url = c.url, let data = await fetch(url),
              let r = try? JSONDecoder().decode(Result.self, from: data),
              !(r.instrumental ?? false) else { return nil }
        if let d = r.duration, abs(d - duration) > 8 { return nil }
        if let s = r.syncedLyrics, !s.isEmpty { return s }
        return nil
    }

    private static func query(title: String, artist: String) async -> [Result]? {
        guard var c = URLComponents(string: "https://lrclib.net/api/search") else { return nil }
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        c.queryItems = items
        guard let url = c.url, let data = await fetch(url) else { return nil }
        return try? JSONDecoder().decode([Result].self, from: data)
    }

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Platine/2.0 (lecteur personnel)", forHTTPHeaderField: "User-Agent")
        guard let (data, http) = try? await URLSession.shared.data(for: request),
              (http as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Titre ou artiste simplifié : sans accents, sans « (feat. …) », sans ponctuation.
    static func norm(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        t = t.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        for sep in [" feat", " ft.", " ft ", " featuring", " - "] {
            if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) }
        }
        return t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    static func matches(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 4 && long.contains(short)
    }
}
