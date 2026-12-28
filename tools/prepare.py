import argparse
import math
import struct
import subprocess
import wave
import zipfile
import zlib
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[1]


def tone(path):
    rate = 48_000
    fade = rate // 10
    frames = 18 * rate
    sample = struct.Struct('<h')
    params = (1, sample.size, rate, frames, 'NONE', 'not compressed')
    try:
        with wave.open(str(path), 'rb') as stream:
            if stream.getparams() == params:
                stream.setpos(frames - 1)
                if len(stream.readframes(1)) == sample.size:
                    return
    except (FileNotFoundError, EOFError, RuntimeError, wave.Error, struct.error):
        pass

    def block(start, end):
        data = bytearray()
        for i in range(start, end):
            gain = min(1, i / fade, (frames - i) / fade)
            value = round(600 * gain * math.sin(2 * math.pi * 220 * i / rate))
            data.extend(sample.pack(value))
        return data

    with TemporaryDirectory(dir=path.parent) as folder:
        staged = Path(folder) / path.name
        with wave.open(str(staged), 'wb') as stream:
            stream.setparams(params)
            stream.writeframesraw(block(0, fade))
            stream.writeframesraw(block(fade, fade * 2) * (frames // fade - 2))
            stream.writeframes(block(frames - fade, frames))
        staged.replace(path)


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


def book_archive(path, entries):
    output = BytesIO()
    with zipfile.ZipFile(output, 'w') as archive:
        for name, data in entries.items():
            compression = zipfile.ZIP_STORED if name == 'mimetype' else zipfile.ZIP_DEFLATED
            archive.writestr(zipfile.ZipInfo(name), data, compress_type=compression)
    update(path, output.getvalue())


def books(folder):
    def chapter(title, *paragraphs, illustration=''):
        text = ''.join(f'<p>{paragraph}</p>' for paragraph in paragraphs)
        return f"""<html xmlns="http://www.w3.org/1999/xhtml" lang="en">
            <head><title>{title}</title></head>
            <body><h1>{title}</h1>{text}{illustration}</body></html>"""

    book_archive(folder / 'fieldwork.epub', {
        'mimetype': 'application/epub+zip',
        'META-INF/container.xml': """<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
            <rootfiles><rootfile full-path="Text/book.opf" media-type="application/oebps-package+xml"/>
            </rootfiles></container>""",
        'Text/book.opf': """<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="id">urn:jukebox:fieldwork</dc:identifier><dc:title>Fieldwork</dc:title>
            <dc:language>en</dc:language><dc:creator>A. Rowan</dc:creator>
            <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata>
            <manifest><item id="nav" properties="nav" href="nav.xhtml" media-type="application/xhtml+xml"/>
            <item id="meadow" href="../Images/meadow.png" media-type="image/png"/>
            <item id="gate" href="gate.xhtml" media-type="application/xhtml+xml"/>
            <item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/>
            <item id="field" href="field.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="field"/><itemref idref="gate"/>
            <itemref idref="notes" linear="no"/></spine></package>""",
        'Text/notes.xhtml': """<html xmlns="http://www.w3.org/1999/xhtml"><body>
            <aside id="beetle"><p>Ground beetles shelter beneath leaves in the meadow.</p></aside>
            </body></html>""",
        'Text/nav.xhtml': """<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
            <head><title>Contents</title></head><body><nav epub:type="toc"><ol>
            <li><a href="field.xhtml">The lower meadow</a></li><li><a href="gate.xhtml">At the gate</a></li>
            </ol></nav></body></html>""",
        'Text/field.xhtml': chapter(
            'The lower meadow',
            'A single poppy opened before the sun cleared the hill. '
            'I unfolded my stool in the wet grass and began to draw. '
            'Each morning I returned to the same spot to mark what had changed.',
            'By the time the shadow of the old ash reached my stool the air was warm enough for '
            'the bees. I counted them, one by one, as they crossed the narrow strip of bare ground '
            'between the poppies and the gate. On the second day I saw five.',
            'On the third day there was a girl at the gate. Her sleeves had been rolled up twice, '
            'and she held a pencil and a piece of brown paper. She called across to me to ask '
            'whether I had ever drawn a bee in flight.',
            'I had to admit I had never tried. She showed me how to start with two dots, one where '
            'the bee had been and the other where I thought it might go. A short stroke of yellow '
            'somewhere in between was enough.',
            'That afternoon we filled the paper from edge to edge. We left it under the stool '
            'to dry and walked up the hill in search of somewhere to put it. The space above the '
            'kitchen table was about the right size.',
            'When we came back the field was in shade. The girl lifted the drawing very carefully '
            'by one corner. On the reverse, the damp grass had made another drawing all its own.'),
        'Text/gate.xhtml': chapter(
            'At the gate', '<a href="notes.xhtml#beetle">Field note 1</a>',
            'When I walked back through the gate, a <em>small</em> <strong>black beetle</strong> '
            'sat on my sleeve, looking for the way home.',
            illustration='<figure><img src="../Images/meadow.png" alt="Pale sun above a green meadow"/>'
                         '<figcaption>The lower meadow, seen from the gate.</figcaption></figure>'),
        'Images/meadow.png': png(640, 320, (92, 135, 141), (55, 97, 78)),
    })
    book_archive(folder / 'signal.cbz', {
        name: (folder / f'{sample}.png').read_bytes()
        for name, sample in [('10.png', 'square'), ('2.png', 'portrait'), ('1.png', 'print')]
    })


def main(arguments=None):
    argparse.ArgumentParser(description='Generate demo fixtures.').parse_args(arguments)
    folder = ROOT / 'Resources/Fixtures'
    folder.mkdir(parents=True, exist_ok=True)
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

    books(folder)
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
