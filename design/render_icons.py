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
  <radialGradient id="sheen" cx="0.2" cy="0.05" r="0.9">
    <stop offset="0" stop-color="#fff" stop-opacity="0.2"/>
    <stop offset="0.6" stop-color="#fff" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="front" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#1b0e52"/>
    <stop offset="1" stop-color="#3b1d9e"/>
  </linearGradient>
  <linearGradient id="middle" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#ff7ad9"/>
    <stop offset="1" stop-color="#8a4dff"/>
  </linearGradient>
  <linearGradient id="back" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#7ad7ff"/>
    <stop offset="1" stop-color="#6b5cff"/>
  </linearGradient>
  <filter id="lift" x="-30%" y="-30%" width="160%" height="170%">
    <feDropShadow dx="0" dy="22" stdDeviation="24" flood-color="#12053d" flood-opacity="0.5"/>
  </filter>
</defs>
"""

# Glyph in a 1024 x 1024 space: a deck of channels, three screens stacked at a slight tilt (cyan, pink, then the
# dark one in front), the front one playing: play glyph, progress bar and a live dot.
TILT = 'transform="rotate(-8 512 512)"'
BACK_SCREENS = (
    '<rect x="330" y="170" width="500" height="330" rx="70" fill="{back}" opacity="{back_opacity}" filter="url(#lift)"/>'
    '<rect x="270" y="250" width="540" height="360" rx="74" fill="{middle}" opacity="{middle_opacity}" filter="url(#lift)"/>'
)
FRONT_SCREEN = '<rect x="200" y="350" width="600" height="410" rx="80" fill="{front}" filter="url(#lift)"/>'
FRONT_RIM = '<rect x="200" y="350" width="600" height="410" rx="80" fill="none" stroke="#fff" stroke-opacity="0.55" stroke-width="6"/>'
PROGRESS = (
    '<rect x="240" y="680" width="300" height="14" rx="7" fill="{mark}" opacity="0.35"/>'
    '<rect x="240" y="680" width="190" height="14" rx="7" fill="{mark}" opacity="0.95"/>'
    '<circle cx="740" cy="400" r="20" fill="{mark}"/>'
)
PLAY = '<path d="M462 470 L462 600 L575 535 Z" fill="{mark}" stroke="{mark}" stroke-width="36" stroke-linejoin="round"/>'


def deck(screen: bool = True, play: bool = True, *, back: str = "url(#back)", middle: str = "url(#middle)",
         front: str = "url(#front)", mark: str = "#fff", back_opacity: float = 0.9, middle_opacity: float = 0.95) -> str:
    parts = []
    if screen:
        parts.append(BACK_SCREENS.format(back=back, middle=middle, back_opacity=back_opacity,
                                         middle_opacity=middle_opacity))
        parts.append(FRONT_SCREEN.format(front=front) + FRONT_RIM)
    if play:
        parts.append(PROGRESS.format(mark=mark) + PLAY.format(mark=mark))
    return f"<g {TILT}>{''.join(parts)}</g>"


def glyph(screen: bool = True, play: bool = True) -> str:
    return deck(screen, play)


def dark_glyph() -> str:
    """Dark mode: the same deck on the system's dark background."""
    return deck()


def tinted_glyph() -> str:
    """Tinted mode: greys on black, which the system recolours with the user's tint; the marks cut out."""
    return deck(back="#fff", middle="#fff", front="#fff", mark="#000", back_opacity=0.35, middle_opacity=0.6)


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
