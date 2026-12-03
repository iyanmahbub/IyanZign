#!/usr/bin/env python3
"""Render the IyanZign app-icon family from the master vector mark.

The master artwork lives at ``Docs/assets/logo.svg`` and is never modified.
This script parses its gradients and geometry, rasterizes the mark with
supersampled anti-aliasing, and writes the complete Apple-platform icon set
into ``Resources/Assets.xcassets/AppIcon.appiconset``:

* iOS / iPadOS 1024x1024 light, dark, tinted, and clear appearances;
* the full macOS scale ladder from 16x16 through 1024x1024;
* a ``Contents.json`` that declares every appearance and scale.

Only the Python standard library is used, so the same command runs on a
workstation and on a clean continuous-integration runner. Output is
deterministic: identical input always produces byte-identical PNG files.

Usage:
    python3 Scripts/generate_icons.py
    python3 Scripts/generate_icons.py --svg Docs/assets/logo.svg --output Resources/Assets.xcassets/AppIcon.appiconset
    python3 Scripts/generate_icons.py --check

Exit codes:
    0  icons are current (or were written)
    1  ``--check`` found drift
    2  usage error or unreadable input
"""

from __future__ import annotations

import argparse
import binascii
import json
import re
import struct
import sys
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

RGBA = Tuple[int, int, int, int]
Point = Tuple[float, float]

SVG_NS = "{http://www.w3.org/2000/svg}"
MASTER_SIZE = 1024
SUPERSAMPLE = 2

IOS_VARIANTS = (
    ("AppIcon-1024.png", None),
    ("AppIcon-1024-dark.png", "dark"),
    ("AppIcon-1024-tinted.png", "tinted"),
    ("AppIcon-1024-clear.png", "clear"),
)

MAC_SIZES = (
    ("16x16", "1x", 16),
    ("16x16", "2x", 32),
    ("32x32", "1x", 32),
    ("32x32", "2x", 64),
    ("128x128", "1x", 128),
    ("128x128", "2x", 256),
    ("256x256", "1x", 256),
    ("256x256", "2x", 512),
    ("512x512", "1x", 512),
    ("512x512", "2x", 1024),
)


class IconError(RuntimeError):
    """Raised when the master artwork cannot be parsed."""


def clamp(value: float, low: float = 0.0, high: float = 255.0) -> int:
    return int(max(low, min(high, round(value))))


def parse_color(value: str, opacity: float = 1.0) -> RGBA:
    value = (value or "").strip()
    if value.startswith("#") and len(value) == 7:
        red = int(value[1:3], 16)
        green = int(value[3:5], 16)
        blue = int(value[5:7], 16)
        return red, green, blue, clamp(opacity * 255)
    if value.startswith("#") and len(value) == 4:
        red = int(value[1] * 2, 16)
        green = int(value[2] * 2, 16)
        blue = int(value[3] * 2, 16)
        return red, green, blue, clamp(opacity * 255)
    if value == "none" or not value:
        return 0, 0, 0, 0
    raise IconError(f"unsupported color {value!r}")


def parse_length(value: Optional[str], default: float = 0.0) -> float:
    if value is None:
        return default
    match = re.match(r"^(-?\d+(?:\.\d+)?)", value.strip())
    return float(match.group(1)) if match else default


def parse_opacity(value: Optional[str], default: float = 1.0) -> float:
    if value is None:
        return default
    try:
        return float(value)
    except ValueError:
        return default


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def mix(a: RGBA, b: RGBA, t: float) -> RGBA:
    return (
        clamp(lerp(a[0], b[0], t)),
        clamp(lerp(a[1], b[1], t)),
        clamp(lerp(a[2], b[2], t)),
        clamp(lerp(a[3], b[3], t)),
    )


def gradient_at(stops: Sequence[Tuple[float, RGBA]], t: float) -> RGBA:
    if not stops:
        return 0, 0, 0, 0
    t = max(0.0, min(1.0, t))
    if t <= stops[0][0]:
        return stops[0][1]
    for (left_offset, left), (right_offset, right) in zip(stops, stops[1:]):
        if t <= right_offset:
            span = right_offset - left_offset
            local = 0.0 if span <= 0 else (t - left_offset) / span
            return mix(left, right, local)
    return stops[-1][1]


def blend(destination: RGBA, source: RGBA) -> RGBA:
    """Source-over compositing for straight-alpha RGBA tuples."""
    if source[3] == 0:
        return destination
    if source[3] == 255 or destination[3] == 0:
        return source
    source_alpha = source[3] / 255.0
    destination_alpha = destination[3] / 255.0
    out_alpha = source_alpha + destination_alpha * (1.0 - source_alpha)
    if out_alpha <= 0:
        return 0, 0, 0, 0
    channels = []
    for index in range(3):
        value = (
            source[index] * source_alpha
            + destination[index] * destination_alpha * (1.0 - source_alpha)
        ) / out_alpha
        channels.append(clamp(value))
    return channels[0], channels[1], channels[2], clamp(out_alpha * 255)


def rounded_rect_distance(x: float, y: float, box: Tuple[float, float, float, float], radius: float) -> float:
    left, top, width, height = box
    center_x = left + width / 2.0
    center_y = top + height / 2.0
    half_width = width / 2.0
    half_height = height / 2.0
    r = min(radius, half_width, half_height)
    qx = abs(x - center_x) - (half_width - r)
    qy = abs(y - center_y) - (half_height - r)
    outside_x = max(qx, 0.0)
    outside_y = max(qy, 0.0)
    return min(max(qx, qy), 0.0) + (outside_x * outside_x + outside_y * outside_y) ** 0.5 - r


def point_in_polygon(x: float, y: float, polygon: Sequence[Point]) -> bool:
    inside = False
    j = len(polygon) - 1
    for i in range(len(polygon)):
        xi, yi = polygon[i]
        xj, yj = polygon[j]
        if (yi > y) != (yj > y):
            crossing = (xj - xi) * (y - yi) / (yj - yi) + xi
            if x < crossing:
                inside = not inside
        j = i
    return inside


PATH_TOKEN = re.compile(r"[MLHVZmlhvz]|-?\d+(?:\.\d+)?")


def parse_path(data: str) -> List[List[Point]]:
    """Parse the M/L/H/V/Z subset used by the master mark."""
    tokens = PATH_TOKEN.findall(data)
    polygons: List[List[Point]] = []
    current: List[Point] = []
    x = y = 0.0
    index = 0
    command = ""
    while index < len(tokens):
        token = tokens[index]
        if token.isalpha():
            command = token
            index += 1
            if command in ("Z", "z"):
                if current:
                    polygons.append(current)
                    current = []
                continue
        if command in ("M", "m", "L", "l"):
            if index + 1 >= len(tokens):
                break
            dx = float(tokens[index])
            dy = float(tokens[index + 1])
            index += 2
            if command in ("m", "l"):
                x += dx
                y += dy
            else:
                x, y = dx, dy
            current.append((x, y))
            if command == "M":
                command = "L"
            elif command == "m":
                command = "l"
        elif command in ("H", "h"):
            dx = float(tokens[index])
            index += 1
            x = x + dx if command == "h" else dx
            current.append((x, y))
        elif command in ("V", "v"):
            dy = float(tokens[index])
            index += 1
            y = y + dy if command == "v" else dy
            current.append((x, y))
        else:
            index += 1
    if current:
        polygons.append(current)
    return polygons


class MasterArtwork:
    """Parsed geometry and paint servers from the master SVG."""

    def __init__(self, svg_path: Path) -> None:
        try:
            root = ET.parse(svg_path).getroot()
        except (OSError, ET.ParseError) as exc:
            raise IconError(f"cannot read {svg_path}: {exc}") from exc
        view_box = root.get("viewBox", "0 0 512 512").split()
        if len(view_box) != 4:
            raise IconError("master SVG has no usable viewBox")
        self.view_size = float(view_box[2])
        self.gradients: Dict[str, List[Tuple[float, RGBA]]] = {}
        for gradient in root.iter(f"{SVG_NS}linearGradient"):
            identifier = gradient.get("id", "")
            stops: List[Tuple[float, RGBA]] = []
            for stop in gradient.iter(f"{SVG_NS}stop"):
                offset_text = stop.get("offset", "0%").strip()
                offset = parse_length(offset_text.replace("%", "")) / (100.0 if "%" in offset_text else 1.0)
                color = parse_color(stop.get("stop-color", "#000000"), parse_opacity(stop.get("stop-opacity")))
                stops.append((offset, color))
            stops.sort(key=lambda item: item[0])
            self.gradients[identifier] = stops
        self.rects: List[Dict[str, object]] = []
        self.paths: List[Dict[str, object]] = []
        self.circles: List[Dict[str, object]] = []
        for element in root:
            tag = element.tag.replace(SVG_NS, "")
            if tag == "rect":
                self.rects.append(
                    {
                        "box": (
                            parse_length(element.get("x")),
                            parse_length(element.get("y")),
                            parse_length(element.get("width")),
                            parse_length(element.get("height")),
                        ),
                        "radius": parse_length(element.get("rx")),
                        "fill": element.get("fill", "#000000"),
                        "fill_opacity": parse_opacity(element.get("fill-opacity")),
                        "stroke": element.get("stroke"),
                        "stroke_opacity": parse_opacity(element.get("stroke-opacity")),
                        "stroke_width": parse_length(element.get("stroke-width")),
                    }
                )
            elif tag == "path":
                self.paths.append(
                    {
                        "polygons": parse_path(element.get("d", "")),
                        "fill": element.get("fill", "#000000"),
                        "fill_opacity": parse_opacity(element.get("fill-opacity")),
                    }
                )
            elif tag == "circle":
                self.circles.append(
                    {
                        "center": (parse_length(element.get("cx")), parse_length(element.get("cy"))),
                        "radius": parse_length(element.get("r")),
                        "fill": element.get("fill", "#000000"),
                        "fill_opacity": parse_opacity(element.get("fill-opacity")),
                    }
                )
        if not self.rects or not self.paths:
            raise IconError("master SVG does not contain the expected mark")

    def paint(self, reference: Optional[str], opacity: float, fallback: str = "#000000") -> object:
        if reference and reference.startswith("url(#"):
            identifier = reference[5:-1]
            return self.gradients.get(identifier, [])
        return parse_color(reference or fallback, opacity)


def render_master(artwork: MasterArtwork, variant: Optional[str]) -> bytearray:
    """Render one 1024x1024 appearance into an RGBA bytearray."""
    size = MASTER_SIZE
    scale = artwork.view_size / size
    sample_count = SUPERSAMPLE * SUPERSAMPLE
    pixels = bytearray(size * size * 4)

    # Appearance overrides. Light uses the master artwork exactly as authored.
    background_override: Optional[List[Tuple[float, RGBA]]] = None
    inner_fill_override: Optional[RGBA] = None
    inner_stroke_override: Optional[RGBA] = None
    border_override: Optional[List[Tuple[float, RGBA]]] = None
    mark_override: Optional[RGBA] = None
    accent_override: Optional[List[Tuple[float, RGBA]]] = None
    canvas: RGBA = (9, 9, 11, 255)
    if variant == "dark":
        canvas = (0, 0, 0, 255)
        background_override = [(0.0, (0, 0, 0, 255)), (1.0, (0, 0, 0, 255))]
        inner_fill_override = (255, 255, 255, 0)
        inner_stroke_override = (255, 255, 255, 24)
        accent_override = [(0.0, (56, 189, 248, 255)), (1.0, (2, 132, 199, 255))]
    elif variant == "tinted":
        canvas = (0, 0, 0, 255)
        background_override = [(0.0, (0, 0, 0, 255)), (1.0, (0, 0, 0, 255))]
        inner_fill_override = (255, 255, 255, 0)
        inner_stroke_override = (255, 255, 255, 56)
        border_override = [(0.0, (255, 255, 255, 120)), (1.0, (255, 255, 255, 70))]
        mark_override = (255, 255, 255, 255)
        accent_override = [(0.0, (255, 255, 255, 255)), (1.0, (225, 225, 230, 255))]
    elif variant == "clear":
        canvas = (0, 0, 0, 0)
        background_override = [(0.0, (255, 255, 255, 132)), (1.0, (255, 255, 255, 46))]
        inner_fill_override = (255, 255, 255, 34)
        inner_stroke_override = (255, 255, 255, 110)
        border_override = [(0.0, (255, 255, 255, 190)), (1.0, (190, 225, 255, 120))]
        mark_override = (255, 255, 255, 244)
        accent_override = [(0.0, (255, 255, 255, 255)), (1.0, (205, 235, 255, 224))]

    outer = artwork.rects[0]
    inner = artwork.rects[1] if len(artwork.rects) > 1 else None
    outer_box = tuple(float(value) for value in outer["box"])  # type: ignore[arg-type]
    outer_radius = float(outer["radius"])
    inner_box = tuple(float(value) for value in inner["box"]) if inner else None  # type: ignore[arg-type]
    inner_radius = float(inner["radius"]) if inner else 0.0
    outer_stroke_width = float(outer["stroke_width"])
    inner_stroke_width = float(inner["stroke_width"]) if inner else 0.0

    outer_fill = background_override if background_override is not None else artwork.paint(str(outer["fill"]), float(outer["fill_opacity"]))
    inner_fill = inner_fill_override if inner_fill_override is not None else (
        artwork.paint(str(inner["fill"]), float(inner["fill_opacity"])) if inner else (0, 0, 0, 0)
    )
    inner_stroke = inner_stroke_override if inner_stroke_override is not None else (
        artwork.paint(str(inner["stroke"]), float(inner["stroke_opacity"])) if inner and inner.get("stroke") else (0, 0, 0, 0)
    )
    border_paint = border_override if border_override is not None else (
        artwork.paint(str(outer["stroke"]), float(outer["stroke_opacity"])) if outer.get("stroke") else (0, 0, 0, 0)
    )

    path_paints: List[Tuple[List[List[Point]], object]] = []
    for index, path in enumerate(artwork.paths):
        if mark_override is not None:
            paint: object = mark_override if index == 0 else (accent_override or mark_override)
        else:
            paint = artwork.paint(str(path["fill"]), float(path["fill_opacity"]))
        path_paints.append((path["polygons"], paint))  # type: ignore[arg-type]
    circle_paints: List[Tuple[Point, float, object]] = []
    for circle in artwork.circles:
        paint = mark_override if mark_override is not None else artwork.paint(str(circle["fill"]), float(circle["fill_opacity"]))
        circle_paints.append((circle["center"], float(circle["radius"]), paint))  # type: ignore[arg-type]

    def paint_at(paint: object, x: float, y: float) -> RGBA:
        if isinstance(paint, list):
            return gradient_at(paint, (x / artwork.view_size + y / artwork.view_size) / 2.0)
        return paint  # type: ignore[return-value]

    sample_count = float(SUPERSAMPLE * SUPERSAMPLE)
    sample_offsets = [(index + 0.5) / SUPERSAMPLE for index in range(SUPERSAMPLE)]

    for row in range(size):
        for column in range(size):
            accum = [0, 0, 0, 0]
            for sample_y in sample_offsets:
                py = (row + sample_y) * scale
                for sample_x in sample_offsets:
                    px = (column + sample_x) * scale
                    color: RGBA = canvas
                    outer_distance = rounded_rect_distance(px, py, outer_box, outer_radius)  # type: ignore[arg-type]
                    if outer_distance <= 0:
                        color = blend(color, paint_at(outer_fill, px, py))
                        if inner_box is not None:
                            inner_distance = rounded_rect_distance(px, py, inner_box, inner_radius)  # type: ignore[arg-type]
                            if inner_distance <= 0:
                                color = blend(color, paint_at(inner_fill, px, py))
                            if inner_stroke_width > 0 and abs(inner_distance) <= inner_stroke_width / 2.0:
                                color = blend(color, paint_at(inner_stroke, px, py))
                        if outer_stroke_width > 0 and abs(outer_distance) <= outer_stroke_width / 2.0:
                            color = blend(color, paint_at(border_paint, px, py))
                        for polygons, paint in path_paints:
                            for polygon in polygons:
                                if point_in_polygon(px, py, polygon):
                                    color = blend(color, paint_at(paint, px, py))
                                    break
                        for center, radius, paint in circle_paints:
                            if (px - center[0]) ** 2 + (py - center[1]) ** 2 <= radius * radius:
                                color = blend(color, paint_at(paint, px, py))
                    accum[0] += color[0]
                    accum[1] += color[1]
                    accum[2] += color[2]
                    accum[3] += color[3]
            offset = (row * size + column) * 4
            pixels[offset] = clamp(accum[0] / sample_count)
            pixels[offset + 1] = clamp(accum[1] / sample_count)
            pixels[offset + 2] = clamp(accum[2] / sample_count)
            pixels[offset + 3] = clamp(accum[3] / sample_count)
    return pixels


def resize_area(source: bytearray, source_size: int, target_size: int) -> bytearray:
    """Area-average resize; exact when the target divides the source."""
    if source_size == target_size:
        return bytearray(source)
    result = bytearray(target_size * target_size * 4)
    ratio = source_size / target_size
    for row in range(target_size):
        y0 = int(row * ratio)
        y1 = max(y0 + 1, int((row + 1) * ratio))
        for column in range(target_size):
            x0 = int(column * ratio)
            x1 = max(x0 + 1, int((column + 1) * ratio))
            totals = [0, 0, 0, 0]
            count = 0
            for sy in range(y0, min(y1, source_size)):
                for sx in range(x0, min(x1, source_size)):
                    offset = (sy * source_size + sx) * 4
                    for channel in range(4):
                        totals[channel] += source[offset + channel]
                    count += 1
            offset = (row * target_size + column) * 4
            for channel in range(4):
                result[offset + channel] = clamp(totals[channel] / max(count, 1))
    return result


def png_chunk(kind: bytes, payload: bytes) -> bytes:
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", binascii.crc32(kind + payload) & 0xFFFFFFFF)


def write_png(path: Path, width: int, height: int, pixels: bytearray) -> None:
    stride = width * 4
    raw = bytearray()
    for row in range(height):
        raw.append(0)
        raw.extend(pixels[row * stride : (row + 1) * stride])
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    content = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", header) + png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + png_chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_bytes(content)
    import os

    os.replace(temporary, path)


def contents_document() -> Dict[str, object]:
    images: List[Dict[str, object]] = []
    for filename, variant in IOS_VARIANTS:
        entry: Dict[str, object] = {
            "filename": filename,
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        }
        if variant:
            entry["appearances"] = [{"appearance": "luminosity", "value": variant}]
        images.append(entry)
    for size_name, scale, _ in MAC_SIZES:
        filename = f"AppIcon-mac-{size_name}{'@' + scale if scale == '2x' else ''}.png"
        images.append(
            {
                "filename": filename,
                "idiom": "mac",
                "scale": scale,
                "size": size_name,
            }
        )
    return {"images": images, "info": {"author": "xcode", "version": 1}}


def generate(svg_path: Path, output_dir: Path, check_only: bool, pwa_dir: Optional[Path] = None) -> List[str]:
    artwork = MasterArtwork(svg_path)
    changed: List[str] = []
    masters: Dict[Optional[str], bytearray] = {}
    for filename, variant in IOS_VARIANTS:
        master = render_master(artwork, variant)
        masters[variant] = master
        target = output_dir / filename
        content = png_bytes(MASTER_SIZE, MASTER_SIZE, master)
        if write_if_changed(target, content, check_only):
            changed.append(str(target))
    light = masters[None]
    for size_name, scale, pixels in MAC_SIZES:
        filename = f"AppIcon-mac-{size_name}{'@' + scale if scale == '2x' else ''}.png"
        resized = resize_area(light, MASTER_SIZE, pixels)
        target = output_dir / filename
        content = png_bytes(pixels, pixels, resized)
        if write_if_changed(target, content, check_only):
            changed.append(str(target))
    contents = (json.dumps(contents_document(), indent=2) + "\n").encode("utf-8")
    if write_if_changed(output_dir / "Contents.json", contents, check_only):
        changed.append(str(output_dir / "Contents.json"))
    if pwa_dir is not None:
        for size in (192, 512):
            resized = resize_area(light, MASTER_SIZE, size)
            target = pwa_dir / f"icon-{size}.png"
            if write_if_changed(target, png_bytes(size, size, resized), check_only):
                changed.append(str(target))
    return changed


def png_bytes(width: int, height: int, pixels: bytearray) -> bytes:
    stride = width * 4
    raw = bytearray()
    for row in range(height):
        raw.append(0)
        raw.extend(pixels[row * stride : (row + 1) * stride])
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", header)
        + png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + png_chunk(b"IEND", b"")
    )


def write_if_changed(path: Path, content: bytes, check_only: bool) -> bool:
    try:
        current = path.read_bytes()
    except FileNotFoundError:
        current = None
    if current == content:
        return False
    if check_only:
        return True
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_bytes(content)
    import os

    os.replace(temporary, path)
    return True


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="generate_icons.py",
        description="Render the IyanZign app-icon family from the master vector mark.",
    )
    parser.add_argument("--svg", type=Path, default=Path("Docs/assets/logo.svg"), help="Master vector artwork (default: Docs/assets/logo.svg)")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("Resources/Assets.xcassets/AppIcon.appiconset"),
        help="App icon set directory (default: Resources/Assets.xcassets/AppIcon.appiconset)",
    )
    parser.add_argument("--pwa-dir", type=Path, default=Path("Docs/website/assets"), help="Directory for PWA icons (default: Docs/website/assets)")
    parser.add_argument("--no-pwa", action="store_true", help="Skip PWA icon generation")
    parser.add_argument("--check", action="store_true", help="Exit 1 when any output would change")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if not args.svg.is_file():
        print(f"error: master artwork not found: {args.svg}", file=sys.stderr)
        return 2
    try:
        changed = generate(args.svg, args.output, args.check, None if args.no_pwa else args.pwa_dir)
    except IconError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    for path in changed:
        print(f"{'drift' if args.check else 'wrote':>7}  {path}")
    if not changed:
        print("icons are current")
    if args.check and changed:
        print(f"error: {len(changed)} icon file(s) out of date", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())