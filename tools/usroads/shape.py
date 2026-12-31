"""Corner finding. Same numbers as CornerFinder in Roads/RoadAnalysis.swift, so a
road found here and one measured on the phone can be compared."""
import numpy as np

STEP, WINDOW, CORNER_R, MIN_TURN = 10.0, 2, 200.0, 20.0


def project(ll):
    kx = 111_320.0 * np.cos(np.radians(ll[0, 1]))
    return np.column_stack([(ll[:, 0] - ll[0, 0]) * kx, (ll[:, 1] - ll[0, 1]) * 110_540.0])


def cumulative(p):
    return np.concatenate([[0.0], np.cumsum(np.hypot(*np.diff(p, axis=0).T))])


def lengths(ll):
    """Running length along lon/lat points, metres. Good for lines of any length."""
    dx = np.diff(ll[:, 0]) * 111_320.0 * np.cos(np.radians((ll[1:, 1] + ll[:-1, 1]) / 2))
    return np.concatenate([[0.0], np.cumsum(np.hypot(dx, np.diff(ll[:, 1]) * 110_540.0))])


def resample(p, cum, step):
    d = np.arange(0, cum[-1], step)
    return np.column_stack([np.interp(d, cum, p[:, 0]), np.interp(d, cum, p[:, 1])]), d


def corners(p):
    """[(start index, end index, sign, min radius m, turn degrees)] for points STEP metres apart."""
    w = WINDOW
    if len(p) < 2 * w + 3:
        return []
    a, b, c = p[:-2 * w], p[w:-w], p[2 * w:]
    ab, bc, ac = b - a, c - b, c - a
    den = np.hypot(*ab.T) * np.hypot(*bc.T) * np.hypot(*ac.T)
    k = np.zeros(len(p))
    k[w:-w] = np.where(den > 0, 2 * (ab[:, 0] * bc[:, 1] - ab[:, 1] * bc[:, 0]) / np.maximum(den, 1e-9), 0)
    s = np.where(k >= 1 / CORNER_R, 1, np.where(k <= -1 / CORNER_R, -1, 0))
    edge = np.flatnonzero(np.diff(np.concatenate([[0], s, [0]])))
    out = []
    n = len(p) - 1
    for i, j in zip(edge[:-1], edge[1:] - 1):
        if s[i] == 0:
            continue
        u, v = p[min(n, i + 1)] - p[max(0, i - 1)], p[min(n, j + 1)] - p[max(0, j - 1)]
        turn = abs((np.degrees(np.arctan2(v[1], v[0]) - np.arctan2(u[1], u[0])) + 180) % 360 - 180)
        if turn >= MIN_TURN:
            out.append((i, j, s[i], 1 / np.abs(k[i:j + 1]).max(), turn))
    return out


def simplify(p, tol):
    """Douglas-Peucker: mask of the points to keep."""
    keep = np.zeros(len(p), bool)
    keep[[0, -1]] = True
    stack = [(0, len(p) - 1)]
    while stack:
        a, b = stack.pop()
        if b <= a + 1:
            continue
        ab, ap = p[b] - p[a], p[a + 1:b] - p[a]
        ln = np.hypot(*ab)
        d = np.abs(ab[0] * ap[:, 1] - ab[1] * ap[:, 0]) / ln if ln > 0 else np.hypot(*ap.T)
        i = int(d.argmax())
        if d[i] > tol:
            m = a + 1 + i
            keep[m] = True
            stack += [(a, m), (m, b)]
    return keep


def climb(e, band=6.0):
    """Metres climbed, ignoring wiggles smaller than `band` (canyon walls leak into the grid)."""
    up, low, high, rising = 0.0, e[0], e[0], True
    ref = e[0]
    for v in e[1:]:
        if rising:
            if v > high:
                high = v
            elif high - v > band:
                up += max(0.0, high - ref)
                rising, low = False, v
        else:
            if v < low:
                low = v
            elif v - low > band:
                ref, high, rising = low, v, True
    if rising:
        up += max(0.0, high - ref)
    return up


def polyline(ll):
    """Google encoded polyline, 5 decimals. ll is lon, lat."""
    out, prev = [], (0, 0)
    for lon, lat in ll:
        cur = (int(round(lat * 1e5)), int(round(lon * 1e5)))
        for a, b in zip(cur, prev):
            v = a - b
            v = ~(v << 1) if v < 0 else v << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        prev = cur
    return "".join(out)
