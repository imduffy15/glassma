#!/usr/bin/env python3
"""Generates the GlassMA logo SVGs and app icon PNGs. Run with `mise run brand` (needs Google Chrome)."""
import pathlib, subprocess, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BRAND = ROOT / "brand"
ASSETS = ROOT / "ios/GlassMA/Assets.xcassets"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

AMBER_TOP, AMBER, INK, NIGHT = "#FFC55C", "#F09A24", "#241509", "#1C130C"

LENS = ("M112 398 Q112 350 160 348 L430 352 Q480 354 478 404 L468 560 "
        "Q458 676 344 676 L268 676 Q168 674 146 566 L134 480 Q130 456 112 440 Z")
BRIDGE = "M470 384 Q512 362 554 384 L550 448 Q512 420 474 448 Z"
# Bar x centre and height; one waveform runs across both lenses.
BARS = [(214, 84), (274, 172), (334, 116), (394, 204), (630, 150), (690, 214), (750, 104), (810, 64)]


def mark(frame, bars):
    rects = "".join(
        f'<rect x="{x - 17}" y="{508 - h / 2:g}" width="34" height="{h}" rx="17"/>' for x, h in BARS)
    return (f'<g fill="{frame}"><path d="{LENS}"/><path d="{LENS}" transform="matrix(-1 0 0 1 1024 0)"/>'
            f'<path d="{BRIDGE}"/></g><g fill="{bars}">{rects}</g>')


def svg(body, box="0 0 1024 1024", size="1024"):
    w, h = box.split()[2:]
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="{box}">{body}</svg>\n')


def background(top, bottom):
    return (f'<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop stop-color="{top}"/>'
            f'<stop offset="1" stop-color="{bottom}"/></linearGradient></defs>'
            '<rect width="1024" height="1024" fill="url(#g)"/>')


def render(source, target):
    with tempfile.TemporaryDirectory() as tmp:
        page = pathlib.Path(tmp) / "icon.html"
        page.write_text(f"<style>*{{margin:0}}svg{{display:block}}</style>{source}")
        subprocess.run([CHROME, "--headless", "--disable-gpu", "--hide-scrollbars",
                        "--force-device-scale-factor=1", "--window-size=1024,1024",
                        f"--screenshot={target}", page.as_uri()], check=True, capture_output=True)


icons = {
    "AppIcon": background(AMBER_TOP, AMBER) + mark(INK, AMBER_TOP),
    "AppIcon-Dark": background("#33220F", NIGHT) + mark(AMBER, NIGHT),
    "AppIcon-Tinted": background("#000", "#000") + mark("#E6E6E6", "#000"),
}
for name, body in icons.items():
    source = svg(body)
    (BRAND / f"{name}.svg").write_text(source)
    render(source, ASSETS / f"AppIcon.appiconset/{name}.png")

crop = "96 330 832 364"
for name, frame, bars in [("logo-light", INK, AMBER), ("logo-dark", AMBER, NIGHT)]:
    source = svg(mark(frame, bars), crop)
    (BRAND / f"{name}.svg").write_text(source)
    (ASSETS / "Logo.imageset" / f"{name}.svg").write_text(source)
