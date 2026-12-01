import AVFoundation
import Foundation

// Test sur Mac : la même séparation que dans l'app, comparée à la référence Python.
let args = CommandLine.arguments
let sep = try StemSeparator(modelURL: URL(fileURLWithPath: args[2]))
var (l, r) = try AudioLoader.stereo(URL(fileURLWithPath: args[1]))
let n = min(l.count, 44_100 * 30)
l = Array(l[0..<n]); r = Array(r[0..<n])
var vl: [Float] = [], vr: [Float] = []
let t0 = Date()
try sep.separate(left: l, right: r, progress: { _ in true }) { a, b in vl += a; vr += b }
print("durée du calcul :", Date().timeIntervalSince(t0), "s pour", Double(n) / 44_100, "s de son")
print("échantillons :", vl.count, "attendus :", n)

// Comparaison avec voix.wav (Python).
let ref = try AudioLoader.stereo(URL(fileURLWithPath: args[3]))
var diff: Float = 0, refE: Float = 0, e: Float = 0
for i in 0..<min(n, ref.left.count) {
    diff += (vl[i] - ref.left[i]) * (vl[i] - ref.left[i])
    refE += ref.left[i] * ref.left[i]
    e += vl[i] * vl[i]
}
print("énergie voix swift :", e, "python :", refE, "écart relatif :", diff / max(refE, 1e-9))
