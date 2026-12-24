"""MacMiniDisc app icons 'Rauchglas' (dark), 'Klarglas' (light) and 'Retro' (beige): MiniDisc top view, full bleed
1024x1024, with an engraved 'MD' lettering on the shutter.
Usage: python3 macminidisc_icons.py OUTDIR [--vorschau]   (needs numpy + Pillow)
--vorschau also writes a preview sheet (all sizes, light and dark background) and a 1:1 close-up of the shutter.
The lettering font (Inter Display Black, only M, D and H, SIL OFL 1.1) is in fonts/ next to this script."""
import colorsys
import os
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

MD_FONT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fonts", "InterDisplay-Black-MD.otf")

S = 2048  # supersampled canvas, downsampled to 1024
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else "out"

yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
X = (xx + 0.5) / S
Y = (yy + 0.5) / S


def hexc(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)], dtype=np.float32)


def cov(sdf):
    """sdf in normalized units -> coverage 0..1, 1px antialias."""
    return np.clip(0.5 - sdf * S, 0, 1).astype(np.float32)


def sd_rrect(x0, y0, x1, y1, r):
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    hx, hy = (x1 - x0) / 2 - r, (y1 - y0) / 2 - r
    qx = np.abs(X - cx) - hx
    qy = np.abs(Y - cy) - hy
    out = np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2)
    inside = np.minimum(np.maximum(qx, qy), 0)
    return out + inside - r


def sd_circle(cx, cy, r):
    return np.sqrt((X - cx) ** 2 + (Y - cy) ** 2) - r


def blur(a, radius_norm):
    im = Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8))
    im = im.filter(ImageFilter.GaussianBlur(radius_norm * S))
    return np.asarray(im, dtype=np.float32) / 255


def shift(a, dx, dy):
    """Shift without wrap-around; edges are extended (shapes that bleed off the canvas stay solid)."""
    sy, sx = int(round(dy * S)), int(round(dx * S))
    pad = max(abs(sy), abs(sx), 1)
    p = np.pad(a, pad, mode="edge")
    return p[pad - sy:pad - sy + S, pad - sx:pad - sx + S]


def vgrad(c0, c1, y0=0.0, y1=1.0):
    t = np.clip((Y - y0) / (y1 - y0), 0, 1)[..., None]
    return c0 * (1 - t) + c1 * t


def over(img, color, alpha):
    """Composite color (HxWx3 or 3) with alpha (HxW) over img."""
    a = alpha[..., None]
    return img * (1 - a) + color * a


def noise_rows(seed, amp, smooth=1.5):
    rng = np.random.default_rng(seed)
    n = rng.normal(0, 1, (S, 1)).astype(np.float32)
    n = np.asarray(Image.fromarray(((n - n.min()) / (np.ptp(n) + 1e-6) * 255).astype(np.uint8)).resize((1, S)), dtype=np.float32)
    n = n / 255 - 0.5
    fine = rng.normal(0, 1, (S, S // 64)).astype(np.float32)
    fine = np.asarray(Image.fromarray(((fine - fine.min()) / (np.ptp(fine)) * 255).astype(np.uint8)).resize((S, S), Image.BILINEAR), dtype=np.float32) / 255 - 0.5
    return (n * 0.7 + fine * 0.3) * amp


def drop_shadow(img, mask, dx=0.0, dy=0.008, radius=0.010, strength=0.45):
    sh = blur(shift(mask, dx, dy), radius) * (1 - mask)
    return over(img, hexc("#000000"), sh * strength)


def finish(img, name):
    im = Image.fromarray(np.clip(img * 255, 0, 255).astype(np.uint8), "RGB")
    im = im.resize((1024, 1024), Image.LANCZOS)
    im.save(f"{OUT}/{name}.png")
    return im


def lettering(text, font_file, cx, cy, cap_h, max_w, stroke, tracking=0.08, inset=0.5, vscale=1.0, hscale=1.0,
              filled=True, ss=4):
    """Solid or contour ('outline') lettering as S x S coverage.
    cx, cy: centre of the ink box; cap_h: cap height; max_w: maximum ink width; stroke: line width
    (all normalised). inset 0.5 keeps the line fully inside the glyph contour, 0 centres it on the contour.
    vscale/hscale stretch the letters vertically/horizontally before the contour is drawn (line width stays even).
    filled=False returns only the contour line (same outer contour; needs scipy)."""
    probe = ImageFont.truetype(font_file, 1000)
    l, t, r, b = probe.getbbox("H")
    size = cap_h * S * ss / ((b - t) / 1000)

    def render(sz):
        f = ImageFont.truetype(font_file, max(8, int(round(sz))))
        widths = [f.getlength(ch) for ch in text]
        W = int(sum(widths) + sz * (tracking * len(text) + 1))
        H = int(sz * 1.6)
        im = Image.new("L", (W, H), 0)
        d = ImageDraw.Draw(im)
        x = sz * 0.5
        for ch, w in zip(text, widths):
            d.text((x, sz * 0.2), ch, font=f, fill=255)
            x += w + sz * tracking
        return im.crop(im.getbbox())

    glyphs = render(size)
    if glyphs.width > max_w * S * ss:
        glyphs = render(size * max_w * S * ss / glyphs.width)
    if vscale != 1.0 or hscale != 1.0:
        glyphs = glyphs.resize((int(round(glyphs.width * hscale)), int(round(glyphs.height * vscale))), Image.LANCZOS)
    pad = int(stroke * S * ss) + 4
    g = np.pad(np.asarray(glyphs, dtype=np.float32) / 255, pad)
    if filled:
        line = g
    else:
        from scipy.ndimage import distance_transform_edt
        inside = g > 0.5
        sdf = distance_transform_edt(~inside) - distance_transform_edt(inside)  # px, >0 outside
        sw = stroke * S * ss
        line = np.clip(sw / 2 - np.abs(sdf + sw * inset) + 0.5, 0, 1)
    h_hi, w_hi = line.shape
    w_lo, h_lo = max(1, round(w_hi / ss)), max(1, round(h_hi / ss))
    lo = np.asarray(Image.fromarray((line * 255).astype(np.uint8)).resize((w_lo, h_lo), Image.BOX),
                    dtype=np.float32) / 255
    out = np.zeros((S, S), np.float32)
    x0 = int(round(cx * S - w_lo / 2))
    y0 = int(round(cy * S - h_lo / 2))
    out[y0:y0 + h_lo, x0:x0 + w_lo] = lo
    return out


def engrave(img, m, depth=1.0, groove="#4A4E56", fill=0.78):
    """Engraved line on brushed metal, light from above: light catch below, dark groove, shadowed top wall."""
    img = over(img, hexc("#FFFFFF"), np.clip(shift(m, 0, 0.0024) - m, 0, 1) * 0.70 * depth)
    img = over(img, hexc(groove), m * fill * depth)
    img = over(img, hexc("#1E2024"), np.clip(m - shift(m, 0, 0.0016), 0, 1) * 0.30 * depth)
    return img


X0, Y0 = X.copy(), Y.copy()


def set_view(zoom=1.0, cx=0.5, cy=0.5):
    global X, Y
    X = (X0 - 0.5) / zoom + cx
    Y = (Y0 - 0.5) / zoom + cy


def hsv(h, s, v):
    h6 = (h % 1.0) * 6
    i = np.floor(h6).astype(int) % 6
    f = h6 - np.floor(h6)
    p = v * (1 - s)
    q = v * (1 - s * f)
    t = v * (1 - s * (1 - f))
    out = np.zeros(h.shape + (3,), np.float32)
    for k, (a, b, c) in enumerate([(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)]):
        m = i == k
        out[..., 0][m] = a[m]
        out[..., 1][m] = b[m]
        out[..., 2][m] = c[m]
    return out


def silver_disc(cx, cy, r):
    """Mirror disc with diffraction rainbow: cyan along the horizontal axis, through green,
    yellow and red towards the vertical, dark at top and bottom (like the reference photo)."""
    dx, dy = X - cx, Y - cy
    rr = np.sqrt(dx ** 2 + dy ** 2) / r
    th = np.arctan2(dy, dx)
    phi = np.abs(np.sin(th + 0.10))
    phi = phi * (0.78 + 0.34 * rr) + 0.018 * np.sin(th * 64) + 0.010 * np.sin(th * 23 + 1.3)
    hue = 0.52 - 0.74 * phi
    val = np.clip((0.97 - phi) / 0.30, 0, 1) ** 0.9 * 0.94 + 0.05
    sat = np.clip(0.92 - 0.25 * np.clip(phi - 0.7, 0, 1), 0, 1)
    col = hsv(hue, sat, val)
    silver = (0.12 + 0.80 * val)[..., None] * np.ones(3, np.float32)
    col = col * 0.82 + silver * 0.18
    col = col * (1 - 0.035 * (np.sin(rr * 320) * 0.5 + 0.5))[..., None]
    return np.clip(col, 0, 1), rr


def draw(name, plastic="smoke", zoom=1.0, view=(0.5, 0.5), rib_pitch=0.044, tri_w=0.009,
         tri=(0.452, 0.085, 0.215, 0.034), show_tab=True, show_tri=True, show_ribbed=True,
         disc_c=(0.445, 0.525), lab=(0.600, 0.352, 0.922, 0.656),
         md_text="MD", md_font=MD_FONT, md_center=(0.870, 0.500),
         md_cap=0.105, md_max_w=0.190, md_stroke=0.0072, md_tracking=0.08, md_vscale=1.3455, md_hscale=1.10, md_filled=True):
    set_view(zoom, *view)
    smoke = plastic == "smoke"

    # --- geometry (normalised to the photo)
    dcx, dcy = disc_c
    dr = 0.425
    rib_part = (0.616, 0.64, 0.896, 1.10)

    # --- plastic shell
    if smoke:
        base = vgrad(hexc("#36373C"), hexc("#1C1D20"), -0.1, 1.1)
        rib_hi, rib_lo, rib_a = hexc("#7B7E86"), hexc("#000000"), 0.55
    else:
        base = vgrad(hexc("#D3D7DD"), hexc("#A9AFB8"), -0.1, 1.1)
        rib_hi, rib_lo, rib_a = hexc("#F7F9FC"), hexc("#6F7680"), 0.65
    img = base + noise_rows(21, 0.010)[..., None]

    # --- disc (seen through the shell)
    disc, rr = silver_disc(dcx, dcy, dr)
    dmask = cov(sd_circle(dcx, dcy, dr))
    tint = 0.80 if smoke else 0.92
    disc_t = disc * tint + (base * (1 - tint) if smoke else base * 0.0 + disc * (1 - tint))
    img = over(img, hexc("#000000"), blur(dmask, 0.004) * 0.25 * (1 - dmask))
    img = over(img, disc_t, dmask)
    rim = np.clip(cov(sd_circle(dcx, dcy, dr)) - cov(sd_circle(dcx, dcy, dr * 0.985)), 0, 1)
    img = over(img, hexc("#E9ECF0"), rim * 0.7)

    # inner dark ring + clear hub ring + metal plate
    ring_dark = np.clip(cov(sd_circle(dcx, dcy, dr * 0.505)) - cov(sd_circle(dcx, dcy, dr * 0.468)), 0, 1)
    img = over(img, hexc("#0D0E10"), ring_dark * 0.9)
    hub_ring = cov(sd_circle(dcx, dcy, dr * 0.468))
    hub_col = vgrad(hexc("#3A3C41"), hexc("#25272B"), dcy - dr * 0.47, dcy + dr * 0.47) if smoke else \
        vgrad(hexc("#AEB3BA"), hexc("#8A9099"), dcy - dr * 0.47, dcy + dr * 0.47)
    img = over(img, hub_col, hub_ring)
    hr = np.sqrt((X - dcx) ** 2 + (Y - dcy) ** 2) / dr
    ridges = (np.sin(hr * 2 * np.pi / 0.028) * 0.5 + 0.5) ** 6
    ridge_zone = hub_ring * (1 - cov(sd_circle(dcx, dcy, dr * 0.255)))
    img = over(img, hexc("#C9CDD3") if smoke else hexc("#F2F4F7"), ridges * ridge_zone * 0.22)
    iris = np.exp(-((hr - 0.455) / 0.012) ** 2) * hub_ring
    img = over(img, hsv(np.arctan2(Y - dcy, X - dcx) / np.pi + 0.3, np.full_like(hr, 0.7), np.ones_like(hr)), iris * 0.55)
    plate = cov(sd_circle(dcx, dcy, dr * 0.245))
    img = over(img, hexc("#000000"), blur(plate, 0.006) * 0.45 * (1 - plate))
    plate_col = vgrad(hexc("#6A645D"), hexc("#3B3733"), dcy - dr * 0.25, dcy + dr * 0.25)
    shine = np.exp(-(((X - (dcx - dr * 0.08)) ** 2 + (Y - (dcy - dr * 0.10)) ** 2) / (dr * 0.12) ** 2))[..., None] * 0.18
    img = over(img, np.clip(plate_col + shine, 0, 1), plate)
    plate_edge = np.clip(plate - cov(sd_circle(dcx, dcy, dr * 0.232)), 0, 1)
    img = over(img, hexc("#9A938A"), plate_edge * 0.8)
    img = over(img, hexc("#121212"), cov(sd_circle(dcx, dcy, dr * 0.032)))

    # --- ribs on the shell (not in the clear disc window)
    clear_window = cov(sd_circle(dcx, dcy, dr * 0.93))
    rib_zone = 1 - clear_window
    k = (X - Y) / rib_pitch
    f = k - np.floor(k)
    line_hi = np.clip(1 - np.abs(f - 0.50) / 0.10, 0, 1)
    line_lo = np.clip(1 - np.abs(f - 0.66) / 0.08, 0, 1)
    img = over(img, rib_lo, line_lo * rib_zone * (0.35 if smoke else 0.30))
    img = over(img, rib_hi, line_hi * rib_zone * rib_a)

    # --- insert triangle (outline)
    tri_col = hexc("#FFFFFF")
    ax, ay = tri[0], tri[1]
    bx, by = tri[0] - tri[3], tri[2]
    cx2, cy2 = tri[0] + tri[3], tri[2]

    # --- write-protect tab (teal)
    if show_tab:
        tab = cov(sd_rrect(0.085, 0.855, 0.185, 0.905, 0.008))
        img = over(img, vgrad(hexc("#8AD6D6"), hexc("#4FA9AA"), 0.855, 0.905), tab)

    # --- shutter: ribbed lower part
    rp = cov(sd_rrect(*rib_part, 0.010)) * (1.0 if show_ribbed else 0.0)
    if show_ribbed:
        img = drop_shadow(img, rp, 0.006, 0.006, 0.010, 0.45)
    rx = (X - rib_part[0]) / 0.0125
    ribv = (np.cos(rx * 2 * np.pi) * 0.5 + 0.5)
    met = (0.30 + 0.62 * ribv ** 0.7)[..., None] * np.ones(3, np.float32)
    rain = hsv(Y * 1.4 + 0.08 * rx, np.full_like(Y, 0.6), np.ones_like(Y))
    met = met * 0.86 + rain * met * 0.16
    met = met * (1.0 - 0.15 * np.clip((Y - 0.64) / 0.4, 0, 1))[..., None]
    img = over(img, np.clip(met, 0, 1), rp)

    # --- shutter: metal label
    lm = cov(sd_rrect(*lab, 0.020))
    img = drop_shadow(img, lm, 0.004, 0.008, 0.010, 0.55)
    lab_col = vgrad(hexc("#E4E6EA"), hexc("#A9ADB4"), lab[1], lab[3]) + noise_rows(31, 0.07)[..., None]
    lab_col = lab_col + (0.08 * np.exp(-((X - 0.70) / 0.08) ** 2))[..., None]
    img = over(img, np.clip(lab_col, 0, 1), lm)
    inset = cov(sd_rrect(lab[0] + 0.018, lab[1] + 0.018, lab[2] - 0.018, lab[3] - 0.018, 0.010))
    img = over(img, hexc("#000000"), np.clip(inset - shift(inset, 0, 0.003), 0, 1) * 0.16)
    img = over(img, hexc("#FFFFFF"), np.clip(inset - shift(inset, 0, -0.003), 0, 1) * 0.45)
    img = over(img, hexc("#FFFFFF"), np.clip(lm - shift(lm, 0, 0.003), 0, 1) * 0.7)
    img = over(img, hexc("#000000"), np.clip(lm - shift(lm, 0, -0.003), 0, 1) * 0.18)

    # --- shutter: engraved lettering
    if md_text:
        tm = lettering(md_text, md_font, md_center[0], md_center[1], md_cap, md_max_w, md_stroke,
                          tracking=md_tracking, vscale=md_vscale, hscale=md_hscale, filled=md_filled)
        if md_filled:
            # solid letters: a little lighter, so the brushed metal still shows through the recess
            img = engrave(img, tm * lm, fill=0.62)
            img = over(img, hexc("#FFFFFF"), tm * lm * np.clip((Y - md_center[1]) / 0.06, 0, 1) * 0.06)
        else:
            img = engrave(img, tm * lm)

    # --- shell gloss
    gloss = np.clip(1 - (X0 * 0.9 + Y0) / 1.1, 0, 1) ** 2.2 * (0.10 if smoke else 0.14)
    img = over(img, hexc("#FFFFFF"), gloss)

    set_view(1.0)
    return finish(img, name)


# --- Retro: the same disc in the beige housing of the app's Retro appearance (colours from Theme.swift)
INK, KEY_EDGE, EDGE = "#2B251B", "#4B3A19", "#8F8060"
YELLOW, ORANGE, RUST = "#E3A72F", "#DB6B27", "#B23A1E"


def ramp(t, stops):
    """Piecewise linear colour ramp; stops: [(position, hex), ...]."""
    ts = [s[0] for s in stops]
    cs = np.array([hexc(s[1]) for s in stops])
    return np.stack([np.interp(t, ts, cs[:, k]) for k in range(3)], -1).astype(np.float32)


def housing():
    """Beige ABS plastic, lit from above left, with a fine grain."""
    img = vgrad(hexc("#E6DBC5"), hexc("#CBBC9F"), -0.05, 1.05)
    grain = np.random.default_rng(5).normal(0, 1, (S // 2, S // 2)).astype(np.float32)
    img = img + (np.asarray(Image.fromarray(grain).resize((S, S), Image.BICUBIC)) * 0.006)[..., None]
    glow = np.exp(-(((X - 0.22) / 0.55) ** 2 + ((Y - 0.05) / 0.40) ** 2))
    return over(img, hexc("#FFFFFF"), glow * 0.22)


def groove(img, y, x0, x1, h=0.0095):
    """Horizontal slot milled into the housing: dark, with a light catch below."""
    g = cov(sd_rrect(x0, y - h / 2, x1, y + h / 2, h / 2))
    img = over(img, hexc("#FFFFFF"), np.clip(shift(g, 0, h * 0.62) - g, 0, 1) * 0.60)
    img = over(img, hexc(KEY_EDGE), g * 0.46)
    return over(img, hexc(INK), np.clip(g - shift(g, 0, h * 0.35), 0, 1) * 0.35)


def retro_disc(cx, cy, r):
    """The rainbow of silver_disc in the colours of the app's stripes: teal along the horizontal axis,
    through yellow, orange and rust to dark brown at top and bottom."""
    th = np.arctan2(Y - cy, X - cx)
    rr = np.sqrt((X - cx) ** 2 + (Y - cy) ** 2) / r
    ang = np.arcsin(np.clip(np.abs(np.sin(th + 0.10)), 0, 1)) / (np.pi / 2)  # 0 horizontal .. 1 vertical
    t = ang * (0.86 + 0.20 * rr) + 0.016 * np.sin(th * 64) + 0.010 * np.sin(th * 23 + 1.3)
    col = ramp(t, [(0, "#4FA3A2"), (0.10, "#2B8285"), (0.22, "#7FA06A"), (0.31, "#EBC25A"), (0.42, YELLOW),
                   (0.55, ORANGE), (0.68, RUST), (0.82, "#5E2214"), (0.95, "#24150D"), (1.2, "#1B110B")])
    col = col * (1 - 0.045 * (np.sin(rr * 320) * 0.5 + 0.5))[..., None]
    return np.clip(col, 0, 1)


def retro_hub(img, cx, cy, r):
    """Dark ring, cream hub with fine ridges, dark clamping plate."""
    hr = np.sqrt((X - cx) ** 2 + (Y - cy) ** 2) / r
    img = over(img, hexc(INK), cov(sd_circle(cx, cy, r * 1.08)))
    c = cov(sd_circle(cx, cy, r))
    img = over(img, vgrad(hexc("#F6EEDD"), hexc("#DCCFB5"), cy - r, cy + r), c)
    ridges = (np.sin(hr * 2 * np.pi / 0.066) * 0.5 + 0.5) ** 5
    zone = np.clip((hr - 0.60) / 0.02, 0, 1) * np.clip((0.97 - hr) / 0.02, 0, 1)
    img = over(img, hexc(EDGE), ridges * c * zone * 0.42)
    pr = r * 0.52
    plate = cov(sd_circle(cx, cy, pr))
    img = over(img, hexc(INK), blur(shift(plate, 0, 0.004), 0.007) * 0.5 * (1 - plate) * c)
    col = vgrad(hexc("#5E5341"), hexc("#2A231A"), cy - pr, cy + pr)
    shine = np.exp(-(((X - cx + pr * .32) ** 2 + (Y - cy + pr * .42) ** 2) / (pr * .5) ** 2))[..., None] * 0.20
    img = over(img, np.clip(col + shine, 0, 1), plate)
    img = over(img, hexc("#A8987A"), np.clip(plate - cov(sd_circle(cx, cy, pr * 0.95)), 0, 1) * 0.8)
    return over(img, hexc("#14100A"), cov(sd_circle(cx, cy, pr * 0.14)))


def draw_retro(name, cx=0.5, cy=0.5, r=0.405, key=(0.715, 0.345, 1.08, 0.645), md_center=(0.866, 0.495)):
    """Beige housing with grooves, disc in the stripe colours, shutter as the orange key 'Transfer'."""
    set_view(1.0)
    white = hexc("#FFFFFF")
    img = housing()

    # --- grooves with rounded ends that stop short of the disc
    pitch, stop = 0.0445, r + 0.046
    for i in range(12):
        dy = (i + 0.5) * pitch
        half = np.sqrt(max(stop ** 2 - dy ** 2, 0))
        for y in (cy - dy, cy + dy):
            for x0, x1 in ([(-0.1, cx - half), (cx + half, 1.1)] if half else [(-0.1, 1.1)]):
                img = groove(img, y, x0, x1)

    # --- round recess and the disc in it
    w = 0.014
    well = cov(sd_circle(cx, cy, r + w))
    img = over(img, white, np.clip(shift(well, 0, 0.005) - well, 0, 1) * 0.75)
    img = over(img, vgrad(hexc("#6E5F42"), hexc("#A8987A"), cy - r - w, cy + r + w), well)
    d = cov(sd_circle(cx, cy, r))
    img = over(img, retro_disc(cx, cy, r), d)
    img = over(img, hexc(INK), np.clip(d - blur(shift(d, 0, 0.010), 0.010), 0, 1) * 0.55)
    img = over(img, hexc("#FFF6DF"), np.clip(d - cov(sd_circle(cx, cy, r * 0.988)), 0, 1) * 0.55)
    img = retro_hub(img, cx, cy, r * 0.46)

    # --- shutter as a raised key (KeyCap in RetroStyle.swift): socket, gradient, light edge
    kx0, ky0, kx1, ky1 = key
    top, bottom = hexc("#E2662B"), hexc("#BD4612")
    cap = cov(sd_rrect(kx0, ky0, kx1, ky1, 0.024))
    socket = cov(sd_rrect(kx0 - 0.002, ky0 - 0.002, kx1 + 0.002, ky1 + 0.016, 0.026))
    img = over(img, hexc(INK), blur(shift(socket, 0, 0.012), 0.014) * 0.42 * (1 - socket))
    img = over(img, bottom * 0.62, socket)
    img = over(img, vgrad(top, bottom, ky0, ky1), cap)
    soft = blur(cap, 0.004)
    img = over(img, white, np.clip(cap - shift(soft, 0, 0.006), 0, 1) * 0.55)
    img = over(img, hexc(KEY_EDGE), np.clip(cap - shift(soft, 0, -0.005), 0, 1) * 0.35)

    # --- lettering, inlaid in cream
    tm = cap * lettering("MD", MD_FONT, *md_center, 0.105, 0.190, 0.0072, tracking=0.08, vscale=1.3455, hscale=1.10)
    img = over(img, white, np.clip(shift(tm, 0, 0.0026) - tm, 0, 1) * 0.55)
    img = over(img, hexc("#FFF3DC"), tm * 0.96)
    img = over(img, hexc("#000000"), np.clip(tm - shift(blur(tm, 0.0012), 0, 0.0030), 0, 1) * 0.35)
    return finish(img, name)


def squircle_mask(size, n=5.0):
    s = size * 4
    g = (np.mgrid[0:s, 0:s].astype(np.float32) + 0.5) / s * 2 - 1
    m = ((np.abs(g[0]) ** n + np.abs(g[1]) ** n) <= 1).astype(np.float32)
    return Image.fromarray((m * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def label_font(size):
    """Label font for the preview sheets: system font on macOS, Inter on Linux, else Pillow's own."""
    for f in ("/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc",
              "/usr/share/fonts/opentype/inter/Inter-Medium.otf"):
        if os.path.exists(f):
            return ImageFont.truetype(f, size)
    return ImageFont.load_default(size)


def preview_sheet(icons, labels, path):
    """Big icon on light and dark background plus 128/64/32/16 px, as in the earlier proposal sheets."""
    W = 600 * len(icons)
    out = Image.new("RGB", (W, 1220), "#FFFFFF")
    d = ImageDraw.Draw(out)
    font = label_font(30)
    big = 360
    for bg, fg, y0 in [("#ECECEF", "#1D1D1F", 0), ("#1E1E22", "#F2F2F4", 610)]:
        d.rectangle([0, y0, W, y0 + 610], fill=bg)
        for i, (icon, lab) in enumerate(zip(icons, labels)):
            cx = i * 600 + 300
            mask = squircle_mask(big)
            pad = 50
            sh = Image.new("L", (big + 2 * pad, big + 2 * pad), 0)
            sh.paste(mask, (pad, pad + 12))
            sh = sh.filter(ImageFilter.GaussianBlur(16)).point(lambda v: int(v * 0.40))
            bx, by = cx - big // 2, y0 + 30
            region = out.crop((bx - pad, by - pad, bx + big + pad, by + big + pad))
            region = Image.composite(Image.new("RGB", region.size, "#000000"), region, sh)
            out.paste(region, (bx - pad, by - pad))
            out.paste(icon.resize((big, big), Image.LANCZOS), (bx, by), mask)
            tw = d.textlength(lab, font=font)
            d.text((cx - tw / 2, y0 + 405), lab, font=font, fill=fg)
            x = cx - (128 + 64 + 32 + 16 + 78) // 2
            for sz in (128, 64, 32, 16):
                out.paste(icon.resize((sz, sz), Image.LANCZOS), (x, y0 + 455 + (128 - sz) // 2), squircle_mask(sz))
                x += sz + 26
    out.save(path)


def closeup_sheet(icons, labels, path, box=(560, 250, 1024, 774)):
    """Shutter close-up at full 1024 px resolution, masked with the icon outline."""
    full = squircle_mask(1024)
    w, h = box[2] - box[0], box[3] - box[1]
    gap = 40
    out = Image.new("RGB", (w * len(icons) + gap * (len(icons) + 1), h + 2 * gap + 50), "#ECECEF")
    d = ImageDraw.Draw(out)
    font = label_font(28)
    for i, (icon, lab) in enumerate(zip(icons, labels)):
        x = gap + i * (w + gap)
        out.paste(icon.crop(box), (x, gap), full.crop(box))
        tw = d.textlength(lab, font=font)
        d.text((x + w / 2 - tw / 2, gap + h + 14), lab, font=font, fill="#1D1D1F")
    out.save(path)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    common = dict(show_tri=False, show_tab=False, show_ribbed=False,
                  disc_c=(0.5, 0.5), lab=(0.725, 0.345, 1.06, 0.655))
    a = draw("rauchglas-1024", "smoke", **common)
    b = draw("klarglas-1024", "clear", **common)
    c = draw_retro("retro-1024")
    if "--vorschau" in sys.argv:
        preview_sheet([a, b, c], ["Dunkel \u00b7 Rauchglas", "Hell \u00b7 Klarglas", "Retro"], f"{OUT}/app-icons-vorschau.png")
        closeup_sheet([a, b, c], ["Rauchglas \u00b7 Klappe 1:1", "Klarglas \u00b7 Klappe 1:1", "Retro \u00b7 Klappe 1:1"],
                      f"{OUT}/app-icons-klappe.png")
    print("ok")
