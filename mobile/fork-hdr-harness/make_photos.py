"""Makes big Ultra HDR photos, and what parts of them should look like according to another decoder."""
import json, struct, sys, random
from io import BytesIO
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps

Image.MAX_IMAGE_PIXELS = None
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
rng = np.random.default_rng(1); random.seed(1)
XMP = b"http://ns.adobe.com/xap/1.0/\0"

def seg(marker, data): return struct.pack(">BBH", 0xFF, marker, len(data) + 2) + data

def xmp(attrs, body=""):
    return seg(0xE1, XMP + f'''<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:Container="http://ns.google.com/photos/1.0/container/" xmlns:Item="http://ns.google.com/photos/1.0/container/item/" xmlns:hdrgm="http://ns.adobe.com/hdr-gain-map/1.0/" {attrs}>{body}</rdf:Description></rdf:RDF></x:xmpmeta>'''.encode())

def header_end(jpeg):
    pos = 2
    while 0xE0 <= jpeg[pos + 1] <= 0xEF: pos += 2 + struct.unpack(">H", jpeg[pos + 2:pos + 4])[0]
    return pos

def ultra_hdr(photo, gain, orientation):
    def jpeg(image, **kw):
        b = BytesIO(); image.save(b, "JPEG", quality=90, **kw); return b.getvalue()
    exif = Image.Exif(); exif[0x0112] = orientation
    g = jpeg(gain); at = header_end(g)
    g = g[:at] + xmp('hdrgm:Version="1.0" hdrgm:GainMapMin="0" hdrgm:GainMapMax="2.3" hdrgm:Gamma="1" hdrgm:OffsetSDR="0.015625" hdrgm:OffsetHDR="0.015625" hdrgm:HDRCapacityMin="0" hdrgm:HDRCapacityMax="2.3" hdrgm:BaseRenditionIsHDR="False"') + g[at:]
    p = jpeg(photo, exif=exif, subsampling="4:2:0"); at = header_end(p)
    item = '<rdf:li rdf:parseType="Resource"><Container:Item Item:Semantic="%s" Item:Mime="image/jpeg"%s/></rdf:li>'
    meta = xmp('hdrgm:Version="1.0"', "<Container:Directory><rdf:Seq>" + item % ("Primary", "") + item % ("GainMap", f' Item:Length="{len(g)}"') + "</rdf:Seq></Container:Directory>")
    def mpf(primary, offset):
        ifd = struct.pack(">H", 3) + struct.pack(">HHI4s", 0xB000, 7, 4, b"0100") + struct.pack(">HHII", 0xB001, 4, 1, 2) + struct.pack(">HHII", 0xB002, 7, 32, 50) + struct.pack(">I", 0)
        return seg(0xE2, b"MPF\0MM\0*" + struct.pack(">I", 8) + ifd + struct.pack(">IIIHH", 0x030000, primary, 0, 0, 0) + struct.pack(">IIIHH", 0, len(g), offset, 0, 0))
    total = len(p) + len(meta) + len(mpf(0, 0))
    tiff = at + len(meta) + 8  # after the marker, the length and "MPF\0"
    return p[:at] + meta + mpf(total, total - tiff) + p[at:] + g

def content(w, h):
    noise = np.kron(rng.normal(0, 14, (512, 512)), np.ones((2, 2))) + rng.normal(0, 10, (1024, 1024))
    a = np.tile(noise.astype(np.int16), (h // 1024 + 1, w // 1024 + 1))[:h, :w]
    x = np.linspace(40, 200, w, dtype=np.int16)[None, :]; y = np.linspace(200, 60, h, dtype=np.int16)[:, None]
    rgb = np.empty((h, w, 3), np.uint8)
    for c, base in enumerate((x, y, 120)): rgb[..., c] = np.clip(a + base, 0, 255)
    image = Image.fromarray(rgb); draw = ImageDraw.Draw(image); font = ImageFont.load_default(60)
    for yy in range(0, h, 400):
        for xx in range(0, w, 400): draw.text((xx + 20, yy + 20), f"{xx//400},{yy//400}", (255, 255, 255), font)
    return image

def gain_map(w, h):
    y, x = np.mgrid[0:h, 0:w]
    return Image.fromarray((((x // 37 + y // 53) % 5) * 45 + (x * 40 // w)).astype(np.uint8))

for name in ("small-gray", "small-color"):
    gain = gain_map(256, 192)
    (out / f"{name}.jpg").write_bytes(ultra_hdr(content(1024, 768), gain if name == "small-gray" else gain.convert("RGB"), 1))

photos = []
# name, stored size, orientation
for name, w, h, orientation in [("mp50-1", 8160, 6120, 1), ("mp50-6", 8160, 6120, 6), ("mp50-3", 8160, 6120, 3),
                                ("mp50-8", 8160, 6120, 8), ("mp50-5", 8160, 6120, 5), ("odd-6", 8165, 6123, 6), ("mp200-6", 16320, 12240, 6)]:
    gain = gain_map(w // 4, h // 4)
    data = ultra_hdr(content(w, h), gain, orientation)
    (out / f"{name}.jpg").write_bytes(data)
    stored = Image.open(BytesIO(data)); stored.load()
    gain = Image.open(BytesIO(data[data.rindex(b"\xff\xd8\xff\xe0\0\x10JFIF"):])); gain.load()
    upright = ImageOps.exif_transpose(stored); W, H = upright.size
    regions = []
    for i, (sample, fx, fy) in enumerate([(1, 0, 0), (1, .45, .55), (1, 1, 1), (2, .3, 1)]):
        g = 64 * sample; rw, rh = 1280 * sample, 960 * sample
        left = int((W - rw) * fx) // g * g; top = int((H - rh) * fy) // g * g
        # Sampling takes the stored pixels in pairs. Start on one, or the comparison is between other pairs.
        if sample > 1 and orientation == 6: left += W % sample
        right = W if fx == 1 else left + rw; bottom = H if fy == 1 else top + rh
        crop = upright.crop((left, top, right, bottom))
        if sample > 1: crop = crop.crop((0, 0, crop.width // sample * sample, crop.height // sample * sample)).resize((crop.width // sample, crop.height // sample), Image.BOX)
        crop.convert("RGB").save(out / f"{name}-{i}.png", compress_level=1)
        # Where that is in the stored photo, found by turning a mask of it back.
        s = {1: lambda l, t, r, b: (l, t, r, b), 3: lambda l, t, r, b: (W - r, H - b, W - l, H - t), 6: lambda l, t, r, b: (t, W - r, b, W - l),
             8: lambda l, t, r, b: (H - b, l, H - t, r), 5: lambda l, t, r, b: (t, l, b, r)}[orientation](left, top, right, bottom)
        # The app widens it to a grid.
        s = (s[0] // g * g, s[1] // g * g, min(-(-s[2] // g) * g, w), min(-(-s[3] // g) * g, h))
        gb = [round(v / 4) for v in s]
        gc = gain.crop(gb)
        if sample > 1: gc = gc.crop((0, 0, gc.width // sample * sample, gc.height // sample * sample)).resize((gc.width // sample, gc.height // sample), Image.BOX)
        gc.convert("RGB").save(out / f"{name}-{i}-gain.png", compress_level=1)
        regions.append(dict(left=left, top=top, right=right, bottom=bottom, sample=sample))
    fit = upright.convert("RGB").resize((1440, round(1440 * H / W)), Image.LANCZOS)
    fit.save(out / f"{name}-fit.png", compress_level=1)
    photos.append(dict(name=name, width=W, height=H, regions=regions))
    print(name, len(data) // 1000, "kB", flush=True)
(out / "photos.json").write_text(json.dumps(photos))
