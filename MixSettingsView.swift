import SwiftUI

/// Réglages du passage d'un morceau à l'autre : aucun, fondu, ou mix comme un DJ.
/// En haut, un schéma montre en direct comment les deux morceaux se croisent.
struct MixSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                MixDiagram(mode: settings.mixMode, curve: settings.mixCurve,
                           length: settings.fadeDuration, brake: settings.mixBrake)
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16))
                Picker("Mode", selection: $settings.mixMode.animation(.smooth(duration: 0.35))) {
                    ForEach(MixMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            } footer: {
                Text(settings.mixMode.detail)
            }

            if settings.mixMode != .off {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(settings.mixMode == .mix ? "Durée du mix" : "Durée du fondu")
                            Spacer()
                            Text("\(Int(settings.fadeDuration)) s")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                        Slider(value: $settings.fadeDuration.animation(.smooth(duration: 0.25)), in: 1...12, step: 1) {
                            Text("Durée")
                        } minimumValueLabel: {
                            Image(systemName: "hare").foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Image(systemName: "tortoise").foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if settings.mixMode == .mix {
                Section {
                    ForEach(MixCurve.allCases) { curve in
                        Button {
                            withAnimation(.smooth(duration: 0.35)) { settings.mixCurve = curve }
                        } label: {
                            HStack(spacing: 14) {
                                CurveIcon(curve: curve)
                                    .frame(width: 44, height: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(curve.label).foregroundStyle(.primary)
                                    Text(curve.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if settings.mixCurve == curve {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Style du mix")
                }

                Section {
                    Toggle(isOn: $settings.mixSync) {
                        Label("Mix intelligent", systemImage: "metronome")
                    }
                    Toggle(isOn: $settings.mixInAlbum) {
                        Label("Mixer dans un album", systemImage: "square.stack")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Entrée du morceau suivant", systemImage: "forward.end")
                            Spacer()
                            Text(settings.mixEntry == 0 ? "Début" : "\(Int(settings.mixEntry)) s")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.mixEntry, in: 0...30, step: 1)
                    }
                    .padding(.vertical, 4)
                    Toggle(isOn: $settings.mixBrake.animation(.smooth(duration: 0.35))) {
                        Label("Freinage vinyle", systemImage: "record.circle")
                    }
                } header: {
                    Text("Comme un DJ")
                } footer: {
                    Text("« Mix intelligent » mesure le tempo des deux morceaux : le suivant prend la vitesse de l’autre et démarre pile sur un battement, pour que les rythmes restent ensemble pendant le mix. « Mixer dans un album » mélange aussi deux morceaux qui se suivent dans le même album. « Entrée » fait démarrer le suivant un peu après son début, pour sauter une intro calme. « Freinage vinyle » ralentit le morceau qui part, comme une platine qu’on arrête.")
                }
            }
        }
        .navigationTitle("Mix et fondu")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: settings.mixMode)
        .sensoryFeedback(.selection, trigger: settings.mixCurve)
    }
}

/// Le schéma : deux bandes (le morceau qui part, celui qui arrive) dont la hauteur suit le volume.
private struct MixDiagram: View {
    let mode: MixMode
    let curve: MixCurve
    let length: Double
    let brake: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let mid = h / 2
            // La zone de mélange, au centre : plus large quand la durée augmente.
            let span = mode == .off ? 0 : w * (0.16 + 0.5 * (length - 1) / 11)
            let start = (w - span) / 2, end = start + span

            func volumes(_ x: Double) -> (out: Double, in: Double) {
                switch mode {
                case .off:
                    return x < w / 2 ? (1, 0) : (0, 1)
                case .fade:
                    // Le premier s'éteint, puis le second monte : ils ne se croisent pas.
                    if x < start { return (1, 0) }
                    if x > end { return (0, 1) }
                    let p = (x - start) / max(1, span)
                    return p < 0.5 ? (1 - p * 2, 0) : (0, (p - 0.5) * 2)
                case .mix:
                    if x < start { return (1, 0) }
                    if x > end { return (0, 1) }
                    return curve.volumes((x - start) / max(1, span))
                }
            }

            func band(_ pick: (Double) -> Double, color: Color, up: Bool) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: mid))
                var x = 0.0
                while x <= w {
                    let v = pick(x)
                    // Une forme d'onde : des vagues dont la hauteur suit le volume.
                    let wave = 0.55 + 0.45 * abs(sin(x / 5.5) * cos(x / 13))
                    let y = mid + (up ? -1 : 1) * v * (mid - 6) * wave
                    path.addLine(to: CGPoint(x: x, y: y))
                    x += 2
                }
                path.addLine(to: CGPoint(x: w, y: mid))
                path.closeSubpath()
                ctx.fill(path, with: .color(color))
            }

            if mode != .off {
                let zone = Path(roundedRect: CGRect(x: start, y: 0, width: span, height: h), cornerRadius: 10)
                ctx.fill(zone, with: .color(.primary.opacity(0.06)))
            }
            band({ volumes($0).out }, color: .pink.opacity(0.85), up: true)
            band({ volumes($0).in }, color: .indigo.opacity(0.85), up: false)
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: mid)); $0.addLine(to: CGPoint(x: w, y: mid)) },
                       with: .color(.primary.opacity(0.15)), lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            Label(brake && mode == .mix ? "Morceau actuel · freiné" : "Morceau actuel", systemImage: "circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.pink)
                .labelStyle(DotLabel())
        }
        .overlay(alignment: .bottomTrailing) {
            Label("Suivant", systemImage: "circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.indigo)
                .labelStyle(DotLabel())
        }
        .animation(.smooth(duration: 0.35), value: length)
        .accessibilityElement()
        .accessibilityLabel("Schéma du passage entre deux morceaux")
    }
}

private struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 6))
            configuration.title
        }
    }
}

/// Petite icône de la courbe d'un style de mix.
private struct CurveIcon: View {
    let curve: MixCurve

    var body: some View {
        Canvas { ctx, size in
            func line(_ pick: (Double) -> Double, _ color: Color) {
                var p = Path()
                for i in 0...30 {
                    let t = Double(i) / 30
                    let pt = CGPoint(x: t * size.width, y: (1 - pick(t)) * (size.height - 4) + 2)
                    i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                }
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
            line({ curve.volumes($0).out }, .pink)
            line({ curve.volumes($0).in }, .indigo)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.06)))
    }
}
