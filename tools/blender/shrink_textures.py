#!/usr/bin/env python3
"""Shrinks every embedded texture of a GLB to at most MAX_PX on its long edge.

Sketchfab car exports carry 2K-4K maps: a single RX-8 is 7 MB, and a field
of twelve cars would stream 80+ MB of textures into the GLES3 renderer.
At gameplay distance 512 px is visually identical and about half the size.

Usable as a module (from convert_car.py) or as a script:
    python3 shrink_textures.py models/converted/car.glb
"""

import io
import json
import struct
import sys

from PIL import Image

MAX_PX = 512


def shrink(path, max_px=MAX_PX):
    """Rewrites `path` in place with smaller textures. Returns (before, after)
    in bytes."""
    d = open(path, 'rb').read()
    off = 12
    cl, _ = struct.unpack('<II', d[off:off + 8])
    off += 8
    j = json.loads(d[off:off + cl])
    boff = off + cl
    bl, _ = struct.unpack('<II', d[boff:boff + 8])
    bin0 = d[boff + 8:boff + 8 + bl]
    new_bin = bytearray()

    def add(b):
        while len(new_bin) % 4:
            new_bin.append(0)
        o = len(new_bin)
        new_bin.extend(b)
        return o

    img_views = {}
    image_mimes = {}
    for image_index, image in enumerate(j.get('images', [])):
        if 'bufferView' in image:
            img_views.setdefault(image['bufferView'], []).append(image_index)
            image_mimes[image_index] = image.get('mimeType')
    new_views = []
    remap = {}
    for i, bv in enumerate(j['bufferViews']):
        o0 = bv.get('byteOffset', 0)
        raw = bin0[o0:o0 + bv['byteLength']]
        if i in img_views:
            try:
                im = Image.open(io.BytesIO(raw))
                if max(im.size) > max_px:
                    sc = max_px / max(im.size)
                    im = im.resize((max(1, int(im.size[0] * sc)),
                                    max(1, int(im.size[1] * sc))),
                                   Image.LANCZOS)
                buf = io.BytesIO()
                im.convert('RGBA').save(buf, 'PNG', optimize=True)
                raw = buf.getvalue()
                for image_index in img_views[i]:
                    image_mimes[image_index] = 'image/png'
            except Exception:
                # Keep both the original bytes and their declared MIME type.
                # Relabeling an undecodable JPEG/KTX/etc. as PNG makes strict
                # importers display the affected materials as white.
                pass
            o = add(raw)
            remap[i] = len(new_views)
            new_views.append({'buffer': 0, 'byteOffset': o,
                              'byteLength': len(raw)})
        else:
            o = add(raw)
            remap[i] = len(new_views)
            nbv = dict(bv)
            nbv['byteOffset'] = o
            nbv['buffer'] = 0
            new_views.append(nbv)
    j['bufferViews'] = new_views
    for image_index, im in enumerate(j.get('images', [])):
        if 'bufferView' in im:
            im['bufferView'] = remap[im['bufferView']]
            if image_mimes.get(image_index):
                im['mimeType'] = image_mimes[image_index]
    j['buffers'] = [{'byteLength': len(new_bin)}]
    js = json.dumps(j, separators=(',', ':')).encode()
    while len(js) % 4:
        js += b' '
    binp = bytes(new_bin)
    while len(binp) % 4:
        binp += b'\0'
    total = 12 + 8 + len(js) + 8 + len(binp)
    out = (struct.pack('<III', 0x46546C67, 2, total)
           + struct.pack('<II', len(js), 0x4E4F534A) + js
           + struct.pack('<II', len(binp), 0x004E4942) + binp)
    open(path, 'wb').write(out)
    return len(d), len(out)


if __name__ == '__main__':
    for p in sys.argv[1:]:
        a, b = shrink(p)
        print('%s: %.1f MB -> %.1f MB' % (p, a / 1048576, b / 1048576))
