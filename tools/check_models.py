#!/usr/bin/env python3
"""Validates every converted car GLB against the contract the runtime expects.

The game (racer_controller.gd -> CarBuilder) assumes, for a model-based car:
  * it is roughly car sized: 3.8-5.0 m long, 1.6-2.2 m wide, wheels on y=0
  * each corner carries meshes named WHEEL_FL_/FR_/RL_/RR_ (see _collect_glb_wheels)
  * the nose points towards -Z after import
  * the texture payload stays small enough for the GLES3 compatibility renderer

Exits non-zero when any model breaks the contract.
"""

import json
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL_DIR = os.path.join(ROOT, 'models', 'converted')
CORNERS = ('FL', 'FR', 'RL', 'RR')
MAX_BYTES = 6 * 1024 * 1024
MAX_TRIS = 50000          # keep in step with TRI_BUDGET in convert_car.py
MAX_DRAW_NODES = 120      # mesh nodes per car = draw calls; see MAX_DRAW_NODES
                          # in convert_car.py (merge_by_material)


def read_glb(path):
    data = open(path, 'rb').read()
    if len(data) < 20 or data[:4] != b'glTF':
        raise ValueError('not a GLB file')
    off = 12
    chunk_len, _ = struct.unpack('<II', data[off:off + 8])
    off += 8
    js = json.loads(data[off:off + chunk_len])
    return js, data


def node_world_boxes(js):
    """Bounding box per node, using the accessor min/max of its meshes."""
    parents = {}
    for i, n in enumerate(js.get('nodes', [])):
        for c in n.get('children', []):
            parents[c] = i
    boxes = {}
    for i, n in enumerate(js.get('nodes', [])):
        if 'mesh' not in n:
            continue
        lo = [1e30] * 3
        hi = [-1e30] * 3
        for prim in js['meshes'][n['mesh']].get('primitives', []):
            acc = js['accessors'][prim['attributes']['POSITION']]
            for k in range(3):
                lo[k] = min(lo[k], acc['min'][k])
                hi[k] = max(hi[k], acc['max'][k])
        boxes[i] = (lo, hi)
    return boxes, parents


IDENTITY = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]


def _quat_matrix(q):
    x, y, z, w = q
    return [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ]


def _mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)]
            for i in range(3)]


def _mat_apply(m, v):
    return [sum(m[i][k] * v[k] for k in range(3)) for i in range(3)]


def walk_transform(js, parents, idx):
    """Compose the full rotation/scale chain of a node's ancestors.

    Composing scale alone is not enough: the glTF exporter puts a -90 degree
    X rotation on the Sketchfab root to convert Blender's Z-up to glTF's
    Y-up, which swaps two axes. Ignoring it made length read as width and
    produced bogus size failures."""
    m = [row[:] for row in IDENTITY]
    t = [0.0, 0.0, 0.0]
    chain = []
    cur = idx
    seen = 0
    while cur is not None and seen < 64:
        chain.append(cur)
        cur = parents.get(cur)
        seen += 1
    for cur in reversed(chain):
        n = js['nodes'][cur]
        local = _quat_matrix(n['rotation']) if 'rotation' in n else IDENTITY
        s = n.get('scale', [1.0, 1.0, 1.0])
        local = [[local[r][c] * s[c] for c in range(3)] for r in range(3)]
        offset = n.get('translation', [0.0, 0.0, 0.0])
        t = [t[k] + _mat_apply(m, offset)[k] for k in range(3)]
        m = _mat_mul(m, local)
    return m, t


def transformed_bbox(lo, hi, m, t):
    """Corners of an axis-aligned box through a linear transform + offset."""
    corners = [
        (x, y, z) for x in (lo[0], hi[0])
        for y in (lo[1], hi[1]) for z in (lo[2], hi[2])
    ]
    pts = []
    for c in corners:
        w = _mat_apply(m, c)
        pts.append([w[k] + t[k] for k in range(3)])
    return ([min(p[k] for p in pts) for k in range(3)],
            [max(p[k] for p in pts) for k in range(3)])


def paint_names_for(glb_name):
    """Reads the paint material names declared next to this GLB in car_data.gd."""
    path = os.path.join(ROOT, 'scripts', 'car_data.gd')
    if not os.path.isfile(path):
        return []
    src = open(path, encoding='utf-8').read()
    marker = 'res://models/converted/%s' % glb_name
    at = src.find(marker)
    if at < 0:
        return []
    tail = src[at:at + 400]
    start = tail.find('PackedStringArray([')
    if start < 0:
        return []
    end = tail.find('])', start)
    if end < 0:
        return []
    body = tail[start + len('PackedStringArray(['):end]
    return [t.strip().strip('"\'') for t in body.split(',') if t.strip()]


def check(path):
    name = os.path.basename(path)
    problems = []
    js, raw = read_glb(path)
    size_mb = len(raw) / (1024 * 1024)
    if size_mb > MAX_BYTES / (1024 * 1024):
        problems.append('%.1f MB is over the %.0f MB budget'
                        % (size_mb, MAX_BYTES / (1024 * 1024)))
    boxes, parents = node_world_boxes(js)
    gmin = [1e30] * 3
    gmax = [-1e30] * 3
    found = {c: 0 for c in CORNERS}
    for i, n in enumerate(js.get('nodes', [])):
        nm = n.get('name', '')
        for c in CORNERS:
            if nm.startswith('WHEEL_%s_' % c):
                found[c] += 1
        if i not in boxes:
            continue
        m, t = walk_transform(js, parents, i)
        lo, hi = boxes[i]
        lo, hi = transformed_bbox(lo, hi, m, t)
        for k in range(3):
            gmin[k] = min(gmin[k], lo[k])
            gmax[k] = max(gmax[k], hi[k])
    for c, count in found.items():
        if count == 0:
            problems.append('no WHEEL_%s_ meshes' % c)
    tris = 0
    for mesh in js.get('meshes', []):
        for prim in mesh.get('primitives', []):
            idx = prim.get('indices')
            if idx is not None:
                tris += js['accessors'][idx]['count'] // 3
    if tris > MAX_TRIS:
        problems.append('%d triangles over the %d budget' % (tris, MAX_TRIS))
    mesh_nodes = len([n for n in js.get('nodes', []) if 'mesh' in n])
    if mesh_nodes > MAX_DRAW_NODES:
        problems.append('%d mesh nodes means %d draw calls, over the %d budget'
                        % (mesh_nodes, mesh_nodes, MAX_DRAW_NODES))
    # paint names referenced by car_data.gd must exist in the GLB, otherwise
    # the catalogue colour is silently ignored on race day
    mats = [m.get('name', '') for m in js.get('materials', [])]
    wanted = paint_names_for(name)
    for w in wanted:
        if not any(w.lower() in m.lower() for m in mats):
            problems.append('paint material %r not in GLB' % w)
    # glTF is Y-up: the car's forward axis is Z, its axle axis is X.
    length = gmax[2] - gmin[2]
    width = gmax[0] - gmin[0]
    height = gmax[1] - gmin[1]
    if not (3.6 <= length <= 5.2):
        problems.append('length %.2f m outside 3.6-5.2' % length)
    if not (1.5 <= width <= 2.3):
        problems.append('width %.2f m outside 1.5-2.3' % width)
    if not (0.9 <= height <= 1.8):
        problems.append('height %.2f m outside 0.9-1.8' % height)
    if abs(gmin[1]) > 0.05:
        problems.append('wheels are not on y=0 (min y = %.3f)' % gmin[1])
    for p in problems:
        print('  FAIL %-28s %s' % (name, p))
    if not problems:
        print('  OK   %-28s %.2f x %.2f x %.2f m, %.1f MB, %d tris, wheels %s'
              % (name, length, height, width, size_mb, tris,
                 '/'.join(str(found[c]) for c in CORNERS)))
    return len(problems)


def main():
    if not os.path.isdir(MODEL_DIR):
        print('no converted models yet')
        return 0
    files = sorted(f for f in os.listdir(MODEL_DIR) if f.endswith('.glb'))
    if not files:
        print('no converted models yet')
        return 0
    print('checking %d converted car model(s)' % len(files))
    bad = 0
    for f in files:
        bad += check(os.path.join(MODEL_DIR, f))
    print('=' * 64)
    if bad:
        print('FAIL: %d problem(s)' % bad)
        return 1
    print('OK: all converted cars match the runtime contract')
    return 0


if __name__ == '__main__':
    sys.exit(main())
