# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy==2.5.5", "scipy==1.18.1", "remotezip==0.12.6"]
# ///

import argparse
import base64
import hashlib
import io
from pathlib import Path
import subprocess
import warnings

import numpy as np
from remotezip import RemoteZip
from scipy import signal
from scipy.io import wavfile


RATE = 48_000
OUTPUT = Path(__file__).resolve().parents[1] / "Sources/Orchestra/Impulses"
MAIR = "repos/APL-Huddersfield/MAIR-Library-and-Renderer/contents/MainArrays/2ch_ORTF"
REVISION = "ef37a42552e6b17d94611856cbd3404e308e10f5"
STAGE = [f"Main_ORTF_M{mic}_S{source}_F{side}.wav" for source in ("03", "06")
         for mic, side in (("01", "L"), ("02", "R"))]
HALL = [f"OMNI/S{source}_M{side}_OMNI_6.wav" for source in "LR" for side in "LR"]
DETMOLD = [
    "SetA_SingleSources/Data/Brahmssaal/OpenArray/C1S1R4.wav",
    "SetA_SingleSources/Data/KonzertHaus/OpenArray/ArtificialReverb/C1S1R2_RevC5.wav",
    "SetA_SingleSources/Data/KonzertHaus/OpenArray/ArtificialReverb/C1S1R2_RevC7.wav",
]


def recordings(folder):
    if folder:
        return {name: (folder / Path(name).name).read_bytes() for name in STAGE + HALL + DETMOLD}
    files = {}
    for name in STAGE:
        encoded = subprocess.check_output(["gh", "api", f"{MAIR}/{name}?ref={REVISION}", "--jq", ".content"])
        files[name] = base64.b64decode(encoded)
    for path, names in [("14901751/files/ChurchIR.zip", HALL), ("4116247/files/DetmoldSRIR_v01.zip", DETMOLD)]:
        with RemoteZip(f"https://zenodo.org/records/{path}", initial_buffer_size=700_000, timeout=120) as archive:
            for name in names:
                files[name] = archive.read(name)
    return files


def samples(data):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", wavfile.WavFileWarning)
        rate, audio = wavfile.read(io.BytesIO(data))
    audio = audio.astype(np.float64)
    if rate != RATE:
        audio = signal.resample_poly(audio, RATE, rate, axis=0, window=("kaiser", 10.0))
    return audio


def render(name, channels, duration, gate_ms):
    frames = round(duration * RATE)
    peaks = np.argmax(np.abs(channels), axis=0)
    starts = peaks.reshape(-1, 2).min(axis=1).repeat(2)
    wet = np.column_stack([x[start:start + frames] for x, start in zip(channels.T, starts)])
    elapsed = (np.arange(frames)[:, None] + starts - peaks) / RATE
    fade = np.clip((elapsed - gate_ms / 1000) / 0.002, 0, 1)
    wet *= np.sin(fade * np.pi / 2) ** 2
    wet = signal.sosfilt(signal.butter(2, 30, "highpass", fs=RATE, output="sos"), wet, axis=0)
    taper = frames // 5
    wet[-taper:] *= np.cos(np.linspace(0, np.pi / 2, taper))[:, None] ** 2
    wet[-1] = 0
    for pair in np.split(wet, 2, axis=1):
        pair /= np.linalg.norm(pair)
    energy = np.cumsum(np.sum(wet[::-1] ** 2, axis=1))[::-1]
    db = 10 * np.log10(np.maximum(energy / energy[0], 1e-16))
    region = (db < -5) & (db > -35)
    slope = np.polyfit(np.flatnonzero(region) / RATE, db[region], 1)[0]
    print(f"{name:10}  {wet.shape[1]} ch  {duration:.2f} s  T30 {-60 / slope:.2f} s")
    wavfile.write(OUTPUT / f"{name}.wav", RATE, wet.astype("<f4"))


def main():
    parser = argparse.ArgumentParser(description="Prepare the bundled 48 kHz reverb responses using gh and Zenodo.")
    parser.add_argument("--sources", type=Path, help="Read the original WAVs from one local folder instead.")
    files = recordings(parser.parse_args().sources)
    checksum = hashlib.sha256(b"".join(files[name] for name in STAGE + HALL + DETMOLD)).hexdigest()
    if checksum != "fff2ba365c055123264b10d69e4e56b9db3836f1e0f0cdc7271131807d236fe3":
        raise ValueError(f"Unexpected source recordings ({checksum})")
    chamber, symphonic, grand = (samples(files[name])[:, [3, 2]] for name in DETMOLD)
    render("chamber", chamber, 1.4, 2)
    render("stage", np.column_stack([samples(files[name]) for name in STAGE]), 2.1, 1.5)
    render("symphonic", symphonic, 2.6, 1)
    render("hall", np.column_stack([samples(files[name]) for name in HALL]), 4.2, 4)
    render("grand", grand, 5.0, 1)


if __name__ == "__main__":
    main()
