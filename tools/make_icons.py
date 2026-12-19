"""Generate VideoCompressor app/tray icons: a sharp graphite tile with a
white play triangle and a blue compression band with a down arrow. Run from
the project root:

    python tools/make_icons.py
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
BASE = 1024


def mix(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return tuple(int(round(c1[i] + (c2[i] - c1[i]) * t)) for i in range(3))  # type: ignore[return-value]


def render_icon(size: int = BASE) -> Image.Image:
    scale = 4
    s = size * scale
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    margin = int(s * 0.035)
    radius = int(s * 0.045)
    x0, y0, x1, y1 = margin, margin, s - margin, s - margin
    w, h = x1 - x0, y1 - y0

    # Vertical graphite gradient.
    grad = Image.new("RGBA", (w, h))
    gp = grad.load()
    top = (30, 36, 52)
    bottom = (13, 16, 25)
    for y in range(h):
        col = mix(top, bottom, y / max(1, h - 1))
        for x in range(w):
            gp[x, y] = (*col, 255)

    tile_mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(tile_mask).rounded_rectangle((0, 0, w - 1, h - 1), radius=radius, fill=255)
    img.paste(grad, (x0, y0), tile_mask)
    draw = ImageDraw.Draw(img)

    # Blue band at the bottom with a slightly slanted top edge, clipped to tile.
    band = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    bd = ImageDraw.Draw(band)
    band_top_left = y0 + h * 0.755
    band_top_right = y0 + h * 0.725
    bd.polygon(
        [(x0, band_top_left), (x1, band_top_right), (x1, y1), (x0, y1)],
        fill=(47, 91, 234, 255),
    )
    mask_full = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask_full).rounded_rectangle((x0, y0, x1 - 1, y1 - 1), radius=radius, fill=255)
    band_alpha = Image.composite(band.getchannel("A"), Image.new("L", (s, s), 0), mask_full)
    img.alpha_composite(Image.merge("RGBA", (*band.split()[:3], band_alpha)))
    draw = ImageDraw.Draw(img)

    # Thin inner border for definition on light backgrounds.
    draw.rounded_rectangle(
        (x0 + int(s * 0.004), y0 + int(s * 0.004), x1 - int(s * 0.005), y1 - int(s * 0.005)),
        radius=radius,
        outline=(74, 86, 110, 255),
        width=max(2, int(s * 0.006)),
    )

    # White play triangle in the upper dark area.
    cx = s * 0.515
    cy = y0 + h * 0.395
    half_h = s * 0.205
    left = s * 0.325
    right = s * 0.705
    draw.polygon(
        [(left, cy - half_h), (left, cy + half_h), (right, cy)],
        fill=(255, 255, 255, 255),
    )

    # White down arrow in the blue band (compression).
    acx = s * 0.5
    arrow_top = y0 + h * 0.785
    arrow_bottom = y0 + h * 0.945
    head_half = s * 0.072
    stem_half = s * 0.028
    neck_y = arrow_bottom - (arrow_bottom - arrow_top) * 0.42
    arrow = [
        (acx - stem_half, arrow_top),
        (acx + stem_half, arrow_top),
        (acx + stem_half, neck_y),
        (acx + head_half, neck_y),
        (acx, arrow_bottom),
        (acx - head_half, neck_y),
        (acx - stem_half, neck_y),
    ]
    draw.polygon(arrow, fill=(255, 255, 255, 255))

    return img.resize((size, size), Image.Resampling.LANCZOS)


def main() -> None:
    icons_dir = ROOT / "assets" / "icons"
    icons_dir.mkdir(parents=True, exist_ok=True)

    base = render_icon(BASE)
    base.resize((512, 512), Image.Resampling.LANCZOS).save(icons_dir / "app_icon.png")
    base.resize((64, 64), Image.Resampling.LANCZOS).save(icons_dir / "tray_icon.png")
    base.resize((32, 32), Image.Resampling.LANCZOS).save(icons_dir / "tray_icon_32.png")

    ico_sizes = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128), (256, 256)]
    base.save(icons_dir / "tray_icon.ico", format="ICO", sizes=ico_sizes)
    base.save(icons_dir / "app_icon.ico", format="ICO", sizes=ico_sizes)

    win_ico = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    win_ico.parent.mkdir(parents=True, exist_ok=True)
    base.save(win_ico, format="ICO", sizes=ico_sizes)

    mac_dir = ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    if mac_dir.exists():
        for px in (16, 32, 64, 128, 256, 512, 1024):
            base.resize((px, px), Image.Resampling.LANCZOS).save(mac_dir / f"app_icon_{px}.png")

    print("Icons written to", icons_dir)


if __name__ == "__main__":
    main()
