"""Makes the built-in songs: our own recordings of old songs nobody owns any more.
Run: python tools/make_songs.py   (needs numpy and ffmpeg)"""
import json, os, subprocess, wave
import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(__file__), '..', 'App', 'Resources', 'Songs')
NOTE = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
midi = lambda s: NOTE[s[0]] + 12 * (int(s[-1]) + 1)
rng = np.random.default_rng(7)

def env(n, a, d):
    t = np.arange(n) / SR
    return np.minimum(1, t / a) * np.exp(-t / d) * np.minimum(1, (n / SR - t) / 0.02)

def lead(m, s):
    n = int(s * SR); t = np.arange(n) / SR; f = hz(m)
    vib = 1 + 0.004 * np.sin(2 * np.pi * 5.5 * t) * np.minimum(1, t / 0.3)
    p = 2 * np.pi * f * np.cumsum(vib) / SR
    return sum(np.sin(k * p) / k ** 1.5 for k in (1, 2, 3, 4, 5)) * env(n, 0.012, 0.9)

def pad(ms, s):
    n = int(s * SR); t = np.arange(n) / SR; x = np.zeros(n)
    for m in ms:
        for det in (-0.06, 0.06):
            x += sum(np.sin(2 * np.pi * hz(m + det) * k * t) / k ** 2 for k in (1, 2, 3))
    return x / len(ms) * np.minimum(1, t / 0.08) * np.minimum(1, (s - t) / 0.08)

def bass(m, s):
    n = int(s * SR); t = np.arange(n) / SR; f = hz(m)
    return np.tanh(1.6 * (np.sin(2 * np.pi * f * t) + 0.35 * np.sin(4 * np.pi * f * t))) * env(n, 0.006, 0.45)

def kick():
    t = np.arange(int(0.28 * SR)) / SR
    return np.sin(2 * np.pi * (48 * t + 9 * (1 - np.exp(-t * 32)))) * np.exp(-t * 14)

def noise(d, decay, smooth=1):
    x = rng.standard_normal(int(d * SR)); x = np.diff(x, prepend=0)
    if smooth > 1: x = np.convolve(x, np.ones(smooth) / smooth, 'same') * smooth ** 0.5
    return x * np.exp(-np.arange(len(x)) / SR * decay)

CH = {'C': ['C4', 'E4', 'G4'], 'F': ['C4', 'F4', 'A4'], 'G': ['B3', 'D4', 'G4'], 'Am': ['C4', 'E4', 'A4'], 'Dm': ['D4', 'F4', 'A4']}
ROOT = {'C': 'C2', 'F': 'F2', 'G': 'G1', 'Am': 'A1', 'Dm': 'D2'}

# lines: (words, [(note, beats)...]); chords: one per bar, for one time through; pickup: beats before bar 1.
SONGS = [
    dict(id='are-you-sleeping', title='Are You Sleeping?', bpm=118, bar=4, pulse=1, pickup=0,
         lines=[('Are you sleeping, are you sleeping', 'C5:1 D5:1 E5:1 C5:1 C5:1 D5:1 E5:1 C5:1'),
                ('Brother John, Brother John', 'E5:1 F5:1 G5:2 E5:1 F5:1 G5:2'),
                ('Morning bells are ringing, morning bells are ringing', 'G5:.5 A5:.5 G5:.5 F5:.5 E5:1 C5:1 G5:.5 A5:.5 G5:.5 F5:.5 E5:1 C5:1'),
                ('Ding, ding, dong, ding, ding, dong', 'C5:1 G4:1 C5:2 C5:1 G4:1 C5:2')],
         chords='C C C C C Am G C'),
    dict(id='good-morning', title='Good Morning to All', bpm=132, bar=3, pulse=1, pickup=1,
         lines=[('Good morning to you', 'G4:1 A4:1 G4:1 C5:1 B4:2'),
                ('Good morning to you', 'G4:1 A4:1 G4:1 D5:1 C5:2'),
                ('Good morning, dear children', 'G4:1 G5:1 E5:1 C5:1 B4:1 A4:1'),
                ('Good morning to all', 'F5:1 E5:1 C5:1 D5:1 C5:2')],
         chords='C G G C C F C C'),
    dict(id='row-your-boat', title='Row, Row, Row Your Boat', bpm=168, bar=3, pulse=1.5, pickup=0,
         lines=[('Row, row, row your boat', 'C5:1.5 C5:1.5 C5:1 D5:.5 E5:1.5'),
                ('Gently down the stream', 'E5:1 D5:.5 E5:1 F5:.5 G5:3'),
                ('Merrily, merrily, merrily, merrily', 'C6:.5 C6:.5 C6:.5 G5:.5 G5:.5 G5:.5 E5:.5 E5:.5 E5:.5 C5:.5 C5:.5 C5:.5'),
                ('Life is but a dream', 'G5:1 F5:.5 E5:1 D5:.5 C5:3')],
         chords='C C C C C Am G C'),
    dict(id='saints', title='When the Saints Go Marching In', bpm=190, bar=4, pulse=1, pickup=3,
         lines=[('Oh, when the saints', 'C5:1 E5:1 F5:1 G5:5'),
                ('Go marching in', 'C5:1 E5:1 F5:1 G5:5'),
                ('Oh, when the saints go marching in', 'C5:1 E5:1 F5:1 G5:2 E5:2 C5:2 E5:2 D5:5'),
                ('Oh Lord, I want to be in that number', 'E5:1 E5:1 D5:1 C5:3 C5:1 E5:2 G5:1 G5:1 G5:1 F5:4'),
                ('When the saints go marching in', '-:1 E5:1 F5:1 G5:2 E5:2 C5:2 D5:2 C5:5')],
         chords='C C C C C C G G C C F F C G C C'),
]

def put(mix, x, at, gain):
    i = int(at * SR); x = x[:max(0, len(mix) - i)]; mix[i:i + len(x)] += x * gain

def make(song):
    beat = 60 / song['bpm']; bar = song['bar']
    lines = [(w, [(n.split(':')[0], float(n.split(':')[1])) for n in ns.split()]) for w, ns in song['lines']]
    beats = sum(b for _, ns in lines for _, b in ns)
    chords = song['chords'].split()
    assert beats == len(chords) * bar, (song['id'], beats, len(chords) * bar)
    intro = 2 * bar; times = 3 if beats * beat < 14 else 2
    total = (intro + beats * times + bar) * beat
    tune, back, drums = (np.zeros(int(total * SR) + SR) for _ in range(3))
    synced = []
    for r in range(times):
        b = intro - song['pickup'] + r * beats
        for words, notes in lines:
            sung = b + (notes[0][1] if notes[0][0] == '-' else 0)
            synced.append(dict(text=words, time=round(sung * beat, 2)))
            for n, d in notes:
                if n != '-':
                    put(tune, lead(midi(n), d * beat), b * beat, 0.30)
                    if r: put(tune, lead(midi(n) - 12, d * beat), b * beat, 0.10)
                b += d
        for i, c in enumerate(chords):
            at = intro + r * beats + i * bar
            put(back, pad([midi(x) for x in CH[c]], bar * beat), at * beat, 0.13)
            for p in np.arange(0, bar, song['pulse']): put(back, bass(midi(ROOT[c]) + 12, song['pulse'] * beat * 0.9), (at + p) * beat, 0.26)
    put(back, pad([midi(x) for x in CH['C']], 2 * bar * beat), 0, 0.13)
    n = 0
    for p in np.arange(0, intro + beats * times, song['pulse']):
        put(drums, kick(), p * beat, 0.6)
        if (n % 2 == 1) if bar != 3 or song['pulse'] != 1 else (p % 3 != 0): put(drums, noise(0.18, 26, 3), p * beat, 0.10)
        put(drums, noise(0.05, 90), (p + song['pulse'] / 2) * beat, 0.05)
        n += 1
    mix = np.tanh(1.25 * (tune + back + drums))
    # A little echo on the tune gives it a room to sit in.
    for k, g in ((1, 0.22), (2, 0.09)):
        d = int(k * 0.75 * beat * SR); mix[d:] += g * tune[:-d]
    mix *= 0.89 / np.abs(mix).max()
    os.makedirs(OUT, exist_ok=True)
    wav = os.path.join(OUT, song['id'] + '.wav')
    with wave.open(wav, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((mix * 32767).astype('<i2').tobytes())
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', wav, '-c:a', 'aac', '-b:a', '128k', wav[:-3] + 'm4a'], check=True)
    os.remove(wav)
    rms = 20 * np.log10(np.sqrt((mix ** 2).mean()))
    print(f"{song['id']}: {len(mix)/SR:.1f}s, average {rms:.1f} dB, {len(synced)} lines")
    return dict(slug=song['id'], title=song['title'], artist='Singrise', duration=round(len(mix) / SR, 2), partCount=len(lines), lines=synced)

if __name__ == '__main__':
    made = [make(s) for s in SONGS]
    json.dump(made, open(os.path.join(OUT, 'songs.json'), 'w', encoding='utf8'), indent=1, ensure_ascii=False)
