import argparse
import math
import struct
import subprocess
import wave
import zlib
from pathlib import Path
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[1]


def tone(path):
    rate = 48_000
    fade = rate // 10
    frames = 18 * rate

    def block(start, end):
        data = bytearray()
        for i in range(start, end):
            gain = min(1, i / fade, (frames - i) / fade)
            value = round(600 * gain * math.sin(2 * math.pi * 220 * i / rate))
            data.extend(struct.pack('<hh', value, value))
        return data

    with wave.open(str(path), 'wb') as stream:
        stream.setparams((2, 2, rate, frames, 'NONE', 'not compressed'))
        stream.writeframesraw(block(0, fade))
        stream.writeframesraw(block(fade, fade * 2) * (frames // fade - 2))
        stream.writeframes(block(frames - fade, frames))


def png(width, height, sky, horizon):
    rows = bytearray()
    center = width * .63
    radius = min(width, height) * .17
    for y in range(height):
        rows.append(0)
        backdrop = bytes(sky if y < height * .55 else horizon)
        span = radius ** 2 - (y - height * .25) ** 2
        if span <= 0:
            rows.extend(backdrop * width)
        else:
            extent = math.sqrt(span)
            left = math.floor(center - extent) + 1
            right = math.ceil(center + extent)
            rows.extend(backdrop * left + bytes((225, 207, 160)) * (right - left) + backdrop * (width - right))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

    header = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b'')


def update(path, data):
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def main(arguments=None):
    parser = argparse.ArgumentParser(description='Generate demo fixtures, or explicitly rebuild the icon.')
    parser.add_argument('--icon', action='store_true', help='Rebuild only the existing installation icon')
    args = parser.parse_args(arguments)
    if args.icon:
        from tools.fixtures.icon import build
        build()
        return
    folder = ROOT / 'Resources/Fixtures'
    folder.mkdir(parents=True, exist_ok=True)
    if not (folder / 'tone.wav').exists():
        tone(folder / 'tone.wav')
    for sample in ("Console/Cloud Relay.m3u", "Harbor Rally.m3u", "Drift Circuit.m3u"):
        disc_set = folder / "Sample collection" / sample
        disc_set.parent.mkdir(parents=True, exist_ok=True)
        if not disc_set.exists():
            disc_set.write_text("#EXTM3U\n")
    cool = ((37, 57, 82), (87, 119, 133))
    warm = ((152, 56, 32), (206, 130, 70))
    for name, width, height, palette in [
        ('wide', 800, 120, cool), ('portrait', 120, 800, warm), ('square', 400, 400, cool),
        ('print', 360, 440, ((30, 90, 88), (80, 145, 116))),
    ]:
        update(folder / (name + '.png'), png(width, height, *palette))

    fixtures = ROOT / 'Tests/JukeboxCoreTests/Fixtures'
    for name in ('tide.mp4', 'shores.pdf'):
        update(folder / name, (fixtures / name).read_bytes())
    cases = [
        ('bridge.wav', 'pcm_s16le', 24000, 1, []),
        ('bridge.mp3', 'libmp3lame', 24000, 1, ['-b:a', '96000']),
        ('bridge.flac', 'flac', 24000, 1, []),
        ('bridge-aac.aac', 'aac', 44100, 2, ['-b:a', '128000', '-f', 'adts']),
        ('bridge-aac.m4a', 'aac', 44100, 2, ['-b:a', '128000']),
        ('bridge-alac.m4a', 'alac', 48000, 2, ['-sample_fmt', 's32p']),
        ('bridge.aiff', 'pcm_s16be', 32000, 1, ['-f', 'aiff']),
    ]
    for name, codec, rate, channels, options in cases:
        output = fixtures / name
        if output.exists() and output.stat().st_size:
            continue
        with TemporaryDirectory(dir=fixtures) as temporary:
            encoded = Path(temporary) / name
            subprocess.run([
                'ffmpeg', '-hide_banner', '-loglevel', 'error', '-nostdin', '-f', 'lavfi',
                '-i', f'sine=frequency=220:sample_rate={rate}:duration=8',
                '-filter_threads', '1', '-threads', '1', '-ac', str(channels),
                '-c:a', codec, *options, str(encoded),
            ], check=True, timeout=20)
            encoded.replace(output)
    print("Invented demo media ready")


if __name__ == '__main__':
    main()
