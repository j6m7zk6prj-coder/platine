"""Référence Python de la séparation voix / instrumental (MDX-Net, Core ML).
Sert à valider sur un Mac (GitHub Actions) le découpage, la STFT et l'iSTFT que l'app refait en Swift."""
import sys, wave, json, numpy as np

import os
N_FFT = int(os.environ.get("N_FFT", 4096)); HOP = 1024; DIM_F = N_FFT // 2; DIM_T = 256
OUT_IS_VOICE = os.environ.get("OUT", "voice") == "voice"
DENOISE = os.environ.get("DENOISE", "0") == "1"
CHUNK = HOP * (DIM_T - 1)
TRIM = N_FFT // 2
GEN = CHUNK - 2 * TRIM
WIN = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(N_FFT) / N_FFT)  # Hann périodique

def stft(x):  # x: (L,) -> (DIM_F, DIM_T) complexe, center=True reflect
    p = np.pad(x, (N_FFT // 2, N_FFT // 2), mode="reflect")
    frames = np.stack([p[t * HOP:t * HOP + N_FFT] * WIN for t in range(DIM_T)], axis=1)
    return np.fft.rfft(frames, axis=0)[:DIM_F]

def istft(S, length):
    full = np.zeros((N_FFT // 2 + 1, S.shape[1]), complex); full[:DIM_F] = S
    frames = np.fft.irfft(full, n=N_FFT, axis=0) * WIN[:, None]
    total = N_FFT + HOP * (S.shape[1] - 1)
    out = np.zeros(total); env = np.zeros(total)
    for t in range(S.shape[1]):
        out[t * HOP:t * HOP + N_FFT] += frames[:, t]
        env[t * HOP:t * HOP + N_FFT] += WIN ** 2
    out = out / np.maximum(env, 1e-8)
    return out[N_FFT // 2:N_FFT // 2 + length]

def separate(mix, model=None):  # mix: (2, n)
    n = mix.shape[1]
    pad = GEN - n % GEN
    mp = np.concatenate([np.zeros((2, TRIM)), mix, np.zeros((2, pad)), np.zeros((2, TRIM))], axis=1)
    outs = []
    for i in range(0, n + pad, GEN):
        w = mp[:, i:i + CHUNK]
        L, R = stft(w[0]), stft(w[1])
        x = np.stack([L.real, L.imag, R.real, R.imag])[None].astype(np.float32)
        if model is None:
            y = x
        else:
            y = list(model.predict({"input": x.astype(np.float16)}).values())[0].astype(np.float64)
            if DENOISE:
                y2 = list(model.predict({"input": (-x).astype(np.float16)}).values())[0].astype(np.float64)
                y = 0.5 * (y - y2)
        Lo = y[0, 0] + 1j * y[0, 1]; Ro = y[0, 2] + 1j * y[0, 3]
        wl, wr = istft(Lo, CHUNK), istft(Ro, CHUNK)
        outs.append(np.stack([wl, wr])[:, TRIM:-TRIM])
    return np.concatenate(outs, axis=1)[:, :n]

def read_wav(path):
    with wave.open(path) as w:
        a = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768
        return a.reshape(-1, w.getnchannels()).T, w.getframerate()

def write_wav(path, x, sr):
    with wave.open(path, "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(sr)
        w.writeframes((np.clip(x.T, -1, 1) * 32767).astype(np.int16).tobytes())

if __name__ == "__main__":
    mix, sr = read_wav(sys.argv[1])
    mix = mix[:, :sr * 30]
    ident = separate(mix)
    print("identité, erreur max :", float(np.abs(ident - mix).max()))
    if len(sys.argv) > 2:
        import coremltools as ct
        m = ct.models.MLModel(sys.argv[2])
        spec = m.get_spec()
        print("entrées :", [(i.name, list(i.type.multiArrayType.shape)) for i in spec.description.input])
        print("sorties :", [(o.name, list(o.type.multiArrayType.shape)) for o in spec.description.output])
        import time; t0 = time.time()
        est = separate(mix, m)
        print("durée python :", time.time() - t0)
        voc, inst = (est, mix - est) if OUT_IS_VOICE else (mix - est, est)
        e = lambda z: float(np.sqrt((z ** 2).mean()))
        print(json.dumps({"rms_mix": e(mix), "rms_voix": e(voc), "rms_instru": e(inst),
                          "corr_voix_mix": float(np.corrcoef(voc.ravel(), mix.ravel())[0, 1])}))
        write_wav("voix.wav", voc, sr); write_wav("instru.wav", inst, sr)
