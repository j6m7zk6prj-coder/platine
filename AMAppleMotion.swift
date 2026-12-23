import SwiftUI
import Observation

// MARK: Pochettes animées d'Apple Music (version haute 3:4, celle du lecteur sur iPhone)
//
// Même méthode que les outils qui téléchargent les pochettes animées (Fetcher, etc.) :
// 1. recherche iTunes publique → identifiant de l'album sur Apple Music ;
// 2. jeton du lecteur web d'Apple Music (le « WebPlayKid » écrit dans son script) ;
// 3. catalogue Apple Music avec extend=editorialVideo → motionDetailTall (flux HLS en 3:4).
// Le résultat (adresse ou « aucune ») est gardé, pour ne demander qu'une fois par album.

@Observable
final class AMAppleMotion {
    static let shared = AMAppleMotion()

    private(set) var tall: [String: URL] = [:]
    @ObservationIgnored private var tried: Set<String> = []
    @ObservationIgnored private var running: Set<String> = []
    @ObservationIgnored private let store = UserDefaults.standard
    private static let cacheKey = "amAppleMotionTall"
    private static let tokenKey = "amAppleWebToken"

    init() {
        if let d = store.dictionary(forKey: Self.cacheKey) as? [String: String] {
            for (k, v) in d {
                tried.insert(k)
                if let u = URL(string: v), !v.isEmpty { tall[k] = u }
            }
        }
    }

    /// La vidéo haute d'Apple Music pour l'album de ce morceau (lance la recherche la première fois).
    @MainActor func tallVideo(for t: Track) -> URL? {
        guard !DemoMode.active else { return Library.demoTallURL }
        let key = t.albumKey
        if let u = tall[key] { return u }
        if !tried.contains(key), !running.contains(key) {
            running.insert(key)
            let artist = t.displayArtist, album = t.displayAlbum
            Task { @MainActor in
                let u = await Self.fetch(artist: artist, album: album)
                self.running.remove(key)
                self.tried.insert(key)
                var d = (self.store.dictionary(forKey: Self.cacheKey) as? [String: String]) ?? [:]
                d[key] = u?.absoluteString ?? ""
                self.store.set(d, forKey: Self.cacheKey)
                if let u { self.tall[key] = u }
            }
        }
        return nil
    }

    // MARK: Réseau

    private struct Search: Decodable {
        struct Item: Decodable {
            let collectionId: Int?
            let collectionName: String?
            let artistName: String?
            let collectionViewUrl: String?
        }
        let results: [Item]
    }

    static func fetch(artist: String, album: String) async -> URL? {
        for country in ["fr", "us"] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: "\(artist) \(album)"), .init(name: "entity", value: "album"),
                            .init(name: "limit", value: "10"), .init(name: "country", value: country)]
            guard let url = c.url,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let s = try? JSONDecoder().decode(Search.self, from: data) else { continue }
            let na = norm(album), nr = norm(artist)
            let hits = s.results.filter { r in
                let a = norm(r.collectionName ?? ""), ar = norm(r.artistName ?? "")
                return (a == na || a.hasPrefix(na) || na.hasPrefix(a)) && (nr.isEmpty || ar.contains(nr) || nr.contains(ar))
            }
            for h in hits.prefix(3) {
                guard let id = h.collectionId else { continue }
                if let u = await tallURL(albumID: id, country: country, page: h.collectionViewUrl) { return u }
            }
        }
        return nil
    }

    private static func tallURL(albumID: Int, country: String, page: String?) async -> URL? {
        for attempt in 0..<2 {
            guard let token = await token(refresh: attempt > 0, page: page) else { return nil }
            var req = URLRequest(url: URL(string: "https://amp-api.music.apple.com/v1/catalog/\(country)/albums/\(albumID)?extend=editorialVideo")!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
            guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 || code == 403 { continue }
            guard code == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["data"] as? [[String: Any]])?.first,
                  let attrs = first["attributes"] as? [String: Any],
                  let ev = attrs["editorialVideo"] as? [String: Any] else { return nil }
            for key in ["motionDetailTall", "motionTallVideo3x4"] {
                if let v = (ev[key] as? [String: Any])?["video"] as? String, let u = URL(string: v) { return u }
            }
            return nil
        }
        return nil
    }

    /// Le jeton public du lecteur web d'Apple Music, lu dans son script (comme le fait Fetcher).
    private static func token(refresh: Bool, page: String?) async -> String? {
        if !refresh, let t = UserDefaults.standard.string(forKey: tokenKey) { return t }
        let pageURL = URL(string: page ?? "") ?? URL(string: "https://music.apple.com/us/album/positions-deluxe-edition/1553944254")!
        guard let (d, _) = try? await URLSession.shared.data(from: pageURL),
              let html = String(data: d, encoding: .utf8),
              let r = html.range(of: #"/assets/index[^"]*\.js"#, options: .regularExpression),
              let js = URL(string: "https://music.apple.com" + html[r]),
              let (jd, _) = try? await URLSession.shared.data(from: js),
              let script = String(data: jd, encoding: .utf8) else { return nil }
        let re = try? NSRegularExpression(pattern: #"ey[A-Za-z0-9_-]+\.ey[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{20,}"#)
        let ns = script as NSString
        for m in re?.matches(in: script, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let jwt = ns.substring(with: m.range)
            var head = String(jwt.split(separator: ".")[0]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while head.count % 4 != 0 { head += "=" }
            if let hd = Data(base64Encoded: head), let s = String(data: hd, encoding: .utf8), s.contains("WebPlayKid") {
                UserDefaults.standard.set(jwt, forKey: tokenKey)
                return jwt
            }
        }
        return nil
    }

    private static func norm(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        for sep in [" (", " [", " - "] { if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) } }
        return t.filter { $0.isLetter || $0.isNumber }
    }
}
