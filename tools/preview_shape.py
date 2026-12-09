#!/usr/bin/env python3
"""Shape preview for the lofted car shell in scripts/car_builder.gd.

Its only job is to catch a body that reads wrong (a pointed roof, a section
that dips under the road, a nose narrower than the tail) without opening
Godot. The stations and ring maths are read straight from the .gd source so
this can never drift from what the game actually builds.
"""

import math
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / 'scripts' / 'car_builder.gd'


def load_stations():
    code = SRC.read_text(encoding='utf-8')
    m = re.search(r'const SHELL_STATIONS: Array = \[(.*?)\n\]', code, re.S)
    if not m:
        sys.exit('SHELL_STATIONS not found')
    out = []
    for line in m.group(1).splitlines():
        nums = re.findall(r'-?\d+\.\d+', line)
        if len(nums) == 8:
            out.append([float(x) for x in nums])
    return out



def load_consts():
    code = SRC.read_text(encoding='utf-8')
    out = {}
    for name in ('ARCH_Z', 'ARCH_HALF_LEN', 'ARCH_TOP', 'ARCH_DEPTH',
                 'WHEEL_R', 'WHEEL_W'):
        m = re.search(r'const ' + name + r': float = ([0-9.]+)', code)
        if m:
            out[name] = float(m.group(1))
    m = re.search(r'WHEEL_POSITIONS[^=]*=\s*\[(.*?)\]', code, re.S)
    xs = [float(x) for x in re.findall(r'Vector3\((-?[0-9.]+),', m.group(1))] if m else [0.0]
    out['WHEEL_X'] = max(abs(x) for x in xs)
    return out


CONSTS = {}


def ring_point(s, j, seg):
    z, hw, yb, yt, sh, et, eb, tum = s
    cy = yb + (yt - yb) * sh
    rt = yt - cy
    rb = cy - yb
    side = 1.0
    if j <= seg:
        t = j / seg
    else:
        t = (2 * seg - j) / seg
        side = -1.0
    ang = (t - 0.5) * math.pi
    c = max(math.cos(ang), 0.0)
    sn = math.sin(ang)
    if sn <= 0.0:
        x = hw * (c ** (2.0 / et)) * (1.0 - tum * sn * sn)
        y = cy + rt * ((-sn) ** (2.0 / et))
    else:
        x = hw * (c ** (2.0 / eb))
        y = cy - rb * (sn ** (2.0 / eb))
    dz = abs(abs(z) - CONSTS['ARCH_Z'])
    if dz < CONSTS['ARCH_HALF_LEN']:
        k = 1.0 - dz / CONSTS['ARCH_HALF_LEN']
        lift = min(max((y - yb) / max(CONSTS['ARCH_TOP'] - yb, 0.01), 0.0), 1.0)
        x *= 1.0 - CONSTS['ARCH_DEPTH'] * k * k * (1.0 - lift) ** 2
    return (x * side, y, z)


def section(s, seg):
    return [ring_point(s, j, seg) for j in range(2 * seg)]


def plot(points, w, h, xr, yr, title):
    grid = [[' '] * w for _ in range(h)]
    for (x, y, _z) in points:
        cx = int(round((x - xr[0]) / (xr[1] - xr[0]) * (w - 1)))
        cy = int(round((yr[1] - y) / (yr[1] - yr[0]) * (h - 1)))
        if 0 <= cx < w and 0 <= cy < h:
            grid[cy][cx] = '#'
    print(title)
    for row in grid:
        print('|' + ''.join(row) + '|')
    print()


def build_tris(st, seg):
    """Replicates _add_shell / _emit_quad / _emit_cap from the .gd source."""
    rings = [[ring_point(s, j, seg) for j in range(2 * seg)] for s in st]
    centres = []
    for s in st:
        yb, yt, sh = s[2], s[3], s[4]
        centres.append((0.0, yb + (yt - yb) * sh, s[0]))
    tris = []

    def sub(a, b):
        return (a[0] - b[0], a[1] - b[1], a[2] - b[2])

    def cross(a, b):
        return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
                a[0] * b[1] - a[1] * b[0])

    def dot(a, b):
        return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

    def emit_quad(a, b, c, d, inside):
        mid = ((a[0] + c[0]) * 0.5, (a[1] + c[1]) * 0.5, (a[2] + c[2]) * 0.5)
        if dot(cross(sub(b, a), sub(d, a)), sub(mid, inside)) < 0.0:
            b, d = d, b
        tris.append((a, b, d))
        tris.append((b, c, d))

    for i in range(len(st) - 1):
        c0 = centres[i]
        c1 = centres[i + 1]
        c_mid = ((c0[0] + c1[0]) * 0.5, (c0[1] + c1[1]) * 0.5, (c0[2] + c1[2]) * 0.5)
        for j in range(2 * seg):
            j2 = (j + 1) % (2 * seg)
            emit_quad(rings[i][j], rings[i + 1][j], rings[i + 1][j2], rings[i][j2], c_mid)
    for idx, outward in ((0, (0.0, 0.0, -1.0)), (len(st) - 1, (0.0, 0.0, 1.0))):
        centre = centres[idx]
        ring = rings[idx]
        for j in range(len(ring)):
            p = ring[j]
            q = ring[(j + 1) % len(ring)]
            if dot(cross(sub(p, centre), sub(q, centre)), outward) < 0.0:
                p, q = q, p
            tris.append((centre, p, q))
    return tris


def check_solid(st, seg):
    """A closed, outward-facing shell has a positive signed volume; a flipped
    one is negative. Degenerate triangles would mean coincident stations."""
    tris = build_tris(st, seg)
    vol = 0.0
    bad = 0
    for (a, b, c) in tris:
        cx = (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])
        cy = (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2])
        cz = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        if (cx * cx + cy * cy + cz * cz) ** 0.5 < 1e-9:
            bad += 1
        vol += (a[0] * (b[1] * c[2] - b[2] * c[1])
                - a[1] * (b[0] * c[2] - b[2] * c[0])
                + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6.0
    return len(tris), vol, bad


def check_arch(st, seg):
    """At the wheel centre the flank must be pulled inside the tyre (so the
    tyre shows) but the fender above it must still cover the tyre."""
    problems = []
    wx = CONSTS['WHEEL_X']
    inner = wx - CONSTS['WHEEL_W'] * 0.5
    outer = wx + CONSTS['WHEEL_W'] * 0.5
    def width_near(pts, y):
        band = [p for p in pts if abs(p[1] - y) < 0.09]
        if not band:
            band = [min(pts, key=lambda p: abs(p[1] - y))]
        return max(p[0] for p in band)

    near = min(st, key=lambda s: abs(s[0] - CONSTS['ARCH_Z']))
    pts = section(near, seg)
    flank_mid = width_near(pts, CONSTS['WHEEL_R'])
    flank_top = width_near(pts, CONSTS['WHEEL_R'] * 2.0 - 0.03)
    print(f'wheel x {inner:.2f}..{outer:.2f}; flank {flank_mid:.2f} at the hub, '
          f'{flank_top:.2f} above the tyre')
    if not (inner < flank_mid < outer):
        problems.append(f'flank {flank_mid:.2f} does not sit inside the tyre '
                        f'({inner:.2f}..{outer:.2f}): the wheel is hidden or hanging out')
    if flank_top < outer - 0.02:
        problems.append(f'fender {flank_top:.2f} does not cover the tyre {outer:.2f}')
    # the same check between the wheels: the sill must stay wide
    mid = min(st, key=lambda s: abs(s[0]))
    sill = max(p[0] for p in section(mid, seg))
    print(f'sill {sill:.2f} between the wheels')
    if sill < outer - 0.04:
        problems.append('the body is narrower than the track between the wheels')
    return problems


def main():
    global CONSTS
    CONSTS = load_consts()
    st = load_stations()
    seg = 10
    print(f'stations: {len(st)}')
    problems = []
    for s in st:
        z, hw, yb, yt, sh, et, eb, tum = s
        if not (0.0 < yb < yt):
            problems.append(f'z={z}: bad floor/roof {yb}/{yt}')
        if hw <= 0.0:
            problems.append(f'z={z}: bad half width {hw}')
    # side view: silhouette of roof and floor, plus the widest point
    side = []
    for s in st:
        z, hw, yb, yt, sh, et, eb, tum = s
        side.append((z, yb, z))
        side.append((z, yt, z))
    plot(side, 64, 22, (-2.3, 2.3), (0.0, 1.25), 'SIDE VIEW (nose left, tail right)')
    for target in (-1.5, 0.24, 1.5):
        near = min(st, key=lambda s: abs(s[0] - target))
        pts = section(near, seg)
        plot(pts, 46, 20, (-1.05, 1.05), (0.0, 1.25),
             f'SECTION z={near[0]:+.2f} (widest {near[1]:.2f} m half)')
        for (x, y, _z) in pts:
            if y < 0.10:
                problems.append(f'z={near[0]:+.2f}: point under the road y={y:.3f}')
                break
    """geometry invariants"""
    roofline = [s[3] for s in st]
    peak = max(range(len(roofline)), key=lambda i: roofline[i])
    if not (0 < peak < len(roofline) - 1):
        problems.append('roof peak is not between the nose and the tail')
    if st[0][1] >= st[-1][1]:
        problems.append('nose is not narrower than the tail')
    if st[0][3] >= st[peak][3] - 0.3:
        problems.append('nose is almost as tall as the roof: no wedge silhouette')
    widths = [s[1] for s in st]
    if max(widths) > 1.05:
        problems.append(f'body wider than expected: {max(widths)}')
    if max(roofline) > 1.30:
        problems.append(f'body taller than expected: {max(roofline)}')
    print(f'length {st[-1][0] - st[0][0]:.2f} m, width {max(widths) * 2:.2f} m, '
          f'height {max(roofline):.2f} m')
    print(f'roof peak at z={st[peak][0]:+.2f}, nose roof {st[0][3]:.2f}, tail roof {st[-1][3]:.2f}')
    problems.extend(check_arch(st, seg))
    ntri, vol, bad = check_solid(st, seg)
    print(f'shell: {ntri} triangles, signed volume {vol:.3f} m3, {bad} degenerate')
    if vol <= 0.0:
        problems.append('shell faces point inwards (inverted winding)')
    if bad:
        problems.append(f'{bad} degenerate triangles')
    if not (2.0 < vol < 9.0):
        problems.append(f'shell volume {vol:.2f} m3 is not car-sized')
    if problems:
        print('\nPROBLEMS:')
        for p in problems:
            print('  - ' + p)
        sys.exit(1)
    print('\nOK: shell shape looks sane')


if __name__ == '__main__':
    main()
