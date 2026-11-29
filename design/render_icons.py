#!/usr/bin/env python3
"""Renders the app icon for iOS (light, dark and tinted), macOS and tvOS from one SVG design.

    python3 design/render_icons.py [--preview out.png]

Needs Python Playwright (Chromium) and Pillow. Writes straight into the asset catalog, and docs/icon.png
for the README.
"""

from __future__ import annotations

import argparse
import io
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "Sources/Resources/Assets.xcassets"
APPICON = ASSETS / "AppIcon.appiconset"
BRAND = ASSETS / "App Icon & Top Shelf Image.brandassets"
README_ICON = ROOT / "docs/icon.png"

# Palette: deep indigo to the app's violet to lavender, lit from the top left.
BG_START = "#2e1a8a"
BG_MID = "#5b2bd9"
BG_END = "#b57bff"

DEFS = f"""
<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="{BG_START}"/>
    <stop offset="0.55" stop-color="{BG_MID}"/>
    <stop offset="1" stop-color="{BG_END}"/>
  </linearGradient>
  <radialGradient id="sheen" cx="0.25" cy="0.05" r="0.9">
    <stop offset="0" stop-color="#fff" stop-opacity="0.16"/>
    <stop offset="0.6" stop-color="#fff" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="glass" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity="0.55"/>
    <stop offset="1" stop-color="#fff" stop-opacity="0.18"/>
  </linearGradient>
  <linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity="0.9"/>
    <stop offset="1" stop-color="#fff" stop-opacity="0.25"/>
  </linearGradient>
  <linearGradient id="violet-glass" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="{BG_MID}" stop-opacity="0.95"/>
    <stop offset="1" stop-color="{BG_END}" stop-opacity="0.85"/>
  </linearGradient>
  <linearGradient id="grey-glass" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity="0.95"/>
    <stop offset="1" stop-color="#fff" stop-opacity="0.6"/>
  </linearGradient>
  <filter id="lift" x="-30%" y="-30%" width="160%" height="170%">
    <feDropShadow dx="0" dy="18" stdDeviation="22" flood-color="#14063d" flood-opacity="0.35"/>
  </filter>
</defs>
"""

# Glyph in a 1024 x 1024 space: frosted glass screens stacked like channels, a play triangle on the front one.
PANES = (
    '<rect x="314" y="200" width="520" height="360" rx="80" fill="#fff" opacity="0.16"/>'
    '<rect x="264" y="280" width="560" height="390" rx="88" fill="#fff" opacity="0.22" filter="url(#lift)"/>'
)
SCREEN = '<rect x="210" y="370" width="600" height="420" rx="96"/>'
PLAY = '<path d="M466 516 L466 644 L578 580 Z" stroke-linejoin="round" stroke-width="40"/>'


def glyph(screen: bool = True, play: bool = True) -> str:
    parts = []
    if screen:
        parts.append(f"""
  {PANES}
  <g filter="url(#lift)">
    <g fill="url(#glass)">{SCREEN}</g>
    <g fill="none" stroke="url(#rim)" stroke-width="6">{SCREEN}</g>
  </g>""")
    if play:
        parts.append(f"""
  <g fill="#fff" stroke="#fff">{PLAY}</g>""")
    return "".join(parts)


def dark_glyph() -> str:
    """Dark mode: the screens in the icon's violet on the system's dark background, the play glyph white."""
    panes = (PANES.replace('fill="#fff"', 'fill="#9b72ff"')
             .replace('opacity="0.16"', 'opacity="0.35"').replace('opacity="0.22"', 'opacity="0.55"'))
    return f"""
  {panes}
  <g filter="url(#lift)">
    <g fill="url(#violet-glass)">{SCREEN}</g>
    <g fill="none" stroke="#c9b0ff" stroke-opacity="0.7" stroke-width="6">{SCREEN}</g>
  </g>
  <g fill="#fff" stroke="#fff">{PLAY}</g>"""


def tinted_glyph() -> str:
    """Tinted mode: greys on black, which the system recolours with the user's tint; the play glyph cut out."""
    return f"""
  {PANES}
  <g fill="url(#grey-glass)">{SCREEN}</g>
  <g fill="#000" stroke="#000">{PLAY}</g>"""


def background(width: int, height: int) -> str:
    return f"""
  <rect width="{width}" height="{height}" fill="url(#bg)"/>
  <rect width="{width}" height="{height}" fill="url(#sheen)"/>"""


def svg(width: int, height: int, body: str) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}">{DEFS}{body}</svg>'
    )


def placed(content: str, width: int, height: int, glyph_height: float) -> str:
    """Centers 1024-space content at a given rendered height."""
    scale = glyph_height / 1024
    dx = (width - 1024 * scale) / 2
    dy = (height - 1024 * scale) / 2
    return f'<g transform="translate({dx:.2f} {dy:.2f}) scale({scale:.5f})">{content}</g>'


def ios() -> str:
    return svg(1024, 1024, background(1024, 1024) + glyph())


def ios_dark() -> str:
    # Transparent: the system draws its dark background behind (iOS 18+ dark icons).
    return svg(1024, 1024, dark_glyph())


def ios_tinted() -> str:
    return svg(1024, 1024, '<rect width="1024" height="1024" fill="#000"/>' + tinted_glyph())


def macos() -> str:
    # Big Sur+ grid: 824 pt body inset in the 1024 canvas, continuous-corner squircle, soft shadow.
    body = (
        '<clipPath id="squircle"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>'
        '<filter id="mac-shadow" x="-20%" y="-20%" width="140%" height="150%">'
        '<feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000" flood-opacity="0.32"/></filter>'
        '<rect x="100" y="100" width="824" height="824" rx="185" fill="#000" filter="url(#mac-shadow)"/>'
        f'<g clip-path="url(#squircle)">{background(1024, 1024)}'
        f'{placed(glyph(), 1024, 1024, 824)}</g>'
        '<rect x="100.5" y="100.5" width="823" height="823" rx="185" fill="none" '
        'stroke="#fff" stroke-opacity="0.18"/>'
    )
    return svg(1024, 1024, body)


def tv_back(width: int, height: int) -> str:
    return svg(width, height, background(width, height) + placed(glyph(play=False), width, height, height * 0.95))


def tv_front(width: int, height: int) -> str:
    return svg(width, height, placed(glyph(screen=False), width, height, height * 0.95))


def top_shelf(width: int, height: int) -> str:
    return svg(width, height, background(width, height) + placed(glyph(), width, height, height * 0.8))


def render(page, markup: str, width: int, height: int, transparent: bool) -> Image.Image:
    page.set_viewport_size({"width": width, "height": height})
    page.set_content(f'<html><body style="margin:0;background:transparent">{markup}</body></html>')
    png = page.screenshot(omit_background=transparent, clip={"x": 0, "y": 0, "width": width, "height": height})
    image = Image.open(io.BytesIO(png))
    return image.convert("RGBA" if transparent else "RGB")


def save(image: Image.Image, path: Path, size: tuple[int, int] | None = None) -> None:
    if size and image.size != size:
        image = image.resize(size, Image.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--preview", type=Path, help="only write a preview sheet to this path")
    args = parser.parse_args()

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        page = browser.new_page()
        ios_icon = render(page, ios(), 1024, 1024, transparent=False)
        ios_dark_icon = render(page, ios_dark(), 1024, 1024, transparent=True)
        ios_tinted_icon = render(page, ios_tinted(), 1024, 1024, transparent=False).convert("L")
        mac_icon = render(page, macos(), 1024, 1024, transparent=True)

        if args.preview:
            sheet = Image.new("RGB", (4152, 1064), "#f2f2f7")
            sheet.paste(ios_icon, (20, 20))
            dark = Image.new("RGB", (1024, 1024), "#1c1c1e")
            dark.paste(ios_dark_icon, (0, 0), ios_dark_icon)
            sheet.paste(dark, (1064, 20))
            sheet.paste(ios_tinted_icon.convert("RGB"), (2108, 20))
            sheet.paste(mac_icon, (3128, 20), mac_icon)
            save(sheet, args.preview)
            browser.close()
            return

        save(ios_icon, APPICON / "AppIcon-iOS.png")
        save(ios_dark_icon, APPICON / "AppIcon-iOS-Dark.png")
        save(ios_tinted_icon, APPICON / "AppIcon-iOS-Tinted.png")
        # README logo: the macOS squircle, which already has its rounded corners.
        save(mac_icon, README_ICON, (256, 256))
        for points in (16, 32, 128, 256, 512):
            save(mac_icon, APPICON / f"AppIcon-mac-{points}.png", (points, points))
            save(mac_icon, APPICON / f"AppIcon-mac-{points}@2x.png", (points * 2, points * 2))

        for stack, (width, height), scales in (
            ("App Icon.imagestack", (400, 240), (1, 2)),
            ("App Icon - App Store.imagestack", (1280, 768), (1,)),
        ):
            for scale in scales:
                suffix = "" if scale == 1 else f"@{scale}x"
                w, h = width * scale, height * scale
                back = render(page, tv_back(w, h), w, h, transparent=False)
                front = render(page, tv_front(w, h), w, h, transparent=True)
                save(back, BRAND / stack / f"Back.imagestacklayer/Content.imageset/Back{suffix}.png")
                save(front, BRAND / stack / f"Front.imagestacklayer/Content.imageset/Front{suffix}.png")

        for name, width in (("Top Shelf Image.imageset", 1920), ("Top Shelf Image Wide.imageset", 2320)):
            for scale in (1, 2):
                suffix = "" if scale == 1 else f"@{scale}x"
                w, h = width * scale, 720 * scale
                save(render(page, top_shelf(w, h), w, h, transparent=False), BRAND / name / f"TopShelf{suffix}.png")

        browser.close()


if __name__ == "__main__":
    main()
