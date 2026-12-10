import SwiftUI
import UIKit

// MARK: - Retours (Human Interface Guidelines : dire ce qui vient de se passer, et laisser annuler)

/// Le petit bandeau en bas : ce qui vient de se passer, avec « Annuler » quand c'est possible.
@MainActor @Observable
final class SimpleFeedback {
    static let shared = SimpleFeedback()

    struct Toast: Equatable {
        let id = UUID()
        var text: String
        var icon: String
        var undo: (() -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    var toast: Toast?
    /// Titres en train d'être supprimés : cachés tout de suite, supprimés pour de bon après le délai.
    private(set) var hidden: Set<UUID> = []
    /// Augmente à chaque ajout à une playlist (l'onglet Playlists rebondit).
    var playlistBump = 0
    /// Retours haptiques : succès (ajout, confirmation).
    var success = 0

    func show(_ text: String, icon: String = "checkmark.circle.fill", undo: (() -> Void)? = nil) {
        toast = Toast(text: text, icon: icon, undo: undo)
    }

    /// Supprime des titres avec 5 secondes pour se rétracter, comme l'annulation d'envoi de Mail.
    func remove(_ ids: Set<UUID>, label: String, library: Library) {
        hidden.formUnion(ids)
        let toast = Toast(text: label, icon: "trash", undo: { [weak self] in
            self?.hidden.subtract(ids)
        })
        self.toast = toast
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.hidden.isSuperset(of: ids) else { return }
            library.remove(ids)
            self.hidden.subtract(ids)
        }
    }

    func isHidden(_ id: UUID) -> Bool { hidden.contains(id) }
}

/// Le bandeau lui-même : matière translucide, symbole, texte, et « Annuler » en bleu.
struct SimpleToastBar: View {
    @Environment(Library.self) private var library
    @State private var feedback = SimpleFeedback.shared

    var body: some View {
        Group {
            if let t = feedback.toast {
                bar(text: t.text, icon: t.icon, undo: t.undo)
                    .id(t.id)
                    .task(id: t.id) {
                        try? await Task.sleep(for: .seconds(t.undo == nil ? 2.5 : 5))
                        if feedback.toast?.id == t.id { feedback.toast = nil }
                    }
            } else if let m = library.message {
                bar(text: m, icon: m.hasPrefix("Impossible") || m.hasPrefix("Aucun") ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                    undo: nil)
                    .task(id: m) {
                        try? await Task.sleep(for: .seconds(2.5))
                        if library.message == m { library.message = nil }
                    }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: feedback.toast)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: library.message)
    }

    private func bar(text: String, icon: String, undo: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(icon == "trash" ? Color.secondary : (icon.hasPrefix("exclamation") ? Color.orange : Color.blue))
                .symbolEffect(.bounce, value: text)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            if let undo {
                Spacer(minLength: 8)
                Button("Annuler") {
                    undo()
                    SimpleFeedback.shared.toast = nil
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.blue)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: undo == nil ? nil : .infinity, alignment: .leading)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(SimpleStyle.line))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Vibration au refrain

/// Repère les refrains dans les paroles synchronisées (les lignes qui reviennent)
/// et donne un petit coup au moment où le refrain commence.
struct SimpleChorusHaptics: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage("simpleChorusHaptic") private var enabled = true
    @State private var starts: [Double] = []
    @State private var last: Double = 0
    @State private var hit = 0

    var body: some View {
        let t = player.currentID.flatMap { library.track($0) }
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            Color.clear
                .onChange(of: Int(player.liveTime * 5)) { _, _ in check() }
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: (t?.id.uuidString ?? "") + (t?.lyrics ?? "")) { starts = Self.chorusStarts(t?.lyrics) }
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.9), trigger: hit)
    }

    private func check() {
        let now = player.liveTime
        defer { last = now }
        guard enabled, player.isPlaying, now > last, now - last < 1 else { return }
        if starts.contains(where: { $0 > last && $0 <= now }) { hit += 1 }
    }

    /// Début de chaque refrain : première ligne d'un groupe de lignes qui reviennent plusieurs fois.
    static func chorusStarts(_ lyrics: String?) -> [Double] {
        guard let lyrics, LyricsParser.isSynced(lyrics) else { return [] }
        let lines = (LyricsParser.parse(lyrics) ?? []).filter { !$0.isInterlude }
        func key(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        var count: [String: Int] = [:]
        for l in lines where key(l.text).count > 6 { count[key(l.text), default: 0] += 1 }
        var result: [Double] = []
        var previousRepeated = false
        for l in lines {
            let repeated = (count[key(l.text)] ?? 0) >= 2
            if repeated && !previousRepeated { result.append(l.time) }
            previousRepeated = repeated
        }
        return result
    }
}

// MARK: - Zoom du mini lecteur vers le lecteur (iOS 18 et plus)

extension View {
    @ViewBuilder func zoomSource(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { matchedTransitionSource(id: id, in: ns) } else { self }
    }

    @ViewBuilder func zoomTransition(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
}
