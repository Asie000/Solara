from __future__ import annotations

import shutil
import sys
from pathlib import Path

from PIL import Image, ImageDraw


def is_icon_pixel(r: int, g: int, b: int) -> bool:
    return b > 85 and b > r * 1.35 and b > g * 1.15


def find_bounds(image: Image.Image) -> tuple[int, int, int, int]:
    rgb = image.convert("RGB")
    pixels = rgb.load()
    xs: list[int] = []
    ys: list[int] = []
    for y in range(rgb.height):
        for x in range(rgb.width):
            r, g, b = pixels[x, y]
            if is_icon_pixel(r, g, b):
                xs.append(x)
                ys.append(y)
    if not xs:
        raise RuntimeError("No blue icon pixels found")
    return min(xs), min(ys), max(xs) + 1, max(ys) + 1


def estimate_radius(
    image: Image.Image,
    bounds: tuple[int, int, int, int],
) -> int:
    rgb = image.convert("RGB")
    pixels = rgb.load()
    x0, y0, x1, y1 = bounds
    height = y1 - y0
    for offset_y in range(height // 2):
        left = None
        for offset_x in range((x1 - x0) // 2):
            r, g, b = pixels[x0 + offset_x, y0 + offset_y]
            if is_icon_pixel(r, g, b):
                left = offset_x
                break
        if left is not None and left <= 1:
            return max(1, offset_y)
    return round(min(x1 - x0, y1 - y0) * 0.2)


def rounded_mask(width: int, height: int, radius: int) -> Image.Image:
    scale = 4
    mask = Image.new("L", (width * scale, height * scale), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle(
        (0, 0, width * scale - 1, height * scale - 1),
        radius=radius * scale,
        fill=255,
    )
    return mask.resize((width, height), Image.Resampling.LANCZOS)


def build_masters(source: Path) -> tuple[Image.Image, Image.Image]:
    image = Image.open(source).convert("RGB")
    bounds = find_bounds(image)
    x0, y0, x1, y1 = bounds
    width, height = x1 - x0, y1 - y0
    center_x = (x0 + x1) // 2
    center_y = (y0 + y1) // 2
    square = image.crop(bounds)
    radius = estimate_radius(image, bounds)
    mask = rounded_mask(width, height, radius)

    transparent = square.convert("RGBA")
    transparent.putalpha(mask)

    sample = image.getpixel((center_x, center_y + height // 3))
    opaque = Image.new("RGBA", (width, height), (*sample[:3], 255))
    opaque.paste(square.convert("RGBA"), (0, 0), mask)

    master_size = 1024
    transparent_master = transparent.resize(
        (master_size, master_size),
        Image.Resampling.LANCZOS,
    )
    opaque_master = opaque.resize(
        (master_size, master_size),
        Image.Resampling.LANCZOS,
    )
    return transparent_master, opaque_master


def save_ico(master: Image.Image, target: Path) -> None:
    sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    master.save(target, format="ICO", sizes=sizes)


def replace_square_icons(master: Image.Image, root: Path) -> None:
    patterns = [
        "android/app/src/main/res/mipmap-*/ic_launcher.png",
        "ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png",
        "macos/Runner/Assets.xcassets/AppIcon.appiconset/*.png",
    ]
    for pattern in patterns:
        for path in root.glob(pattern):
            with Image.open(path) as existing:
                size = existing.size
            resized = master.resize(size, Image.Resampling.LANCZOS)
            resized.save(path, format="PNG", optimize=True)


def main() -> None:
    if len(sys.argv) < 2:
        raise SystemExit("Usage: generate_icons.py <source.png> [project-root]")
    source = Path(sys.argv[1])
    root = Path(sys.argv[2]) if len(sys.argv) >= 3 else Path(__file__).resolve().parent.parent
    transparent, opaque = build_masters(source)

    assets = root / "assets"
    assets.mkdir(parents=True, exist_ok=True)
    transparent.save(assets / "app_icon.png", format="PNG", optimize=True)
    transparent.save(assets / "app_icon_master.png", format="PNG", optimize=True)
    save_ico(transparent, assets / "app_icon.ico")
    shutil.copyfile(assets / "app_icon.ico", root / "windows/runner/resources/app_icon.ico")

    replace_square_icons(transparent, root)
    ios_icon_dir = root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for path in ios_icon_dir.glob("*.png"):
        with Image.open(path) as existing:
            size = existing.size
        opaque.resize(size, Image.Resampling.LANCZOS).convert("RGB").save(
            path,
            format="PNG",
            optimize=True,
        )

    print(f"Source bounds: {find_bounds(Image.open(source).convert('RGB'))}")
    print(f"Generated: {assets / 'app_icon.png'}")


if __name__ == "__main__":
    main()
