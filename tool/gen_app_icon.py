"""One-off generator for the Android launcher icons.

Source: bgm_downloader_v6i AppIcon 1024x1024 PNG (opaque white background).
Outputs:
  res/mipmap-<density>/ic_launcher.png             legacy square icon (opaque)
  res/mipmap-<density>/ic_launcher_round.png       legacy round icon (transparent corners)
  res/mipmap-<density>/ic_launcher_foreground.png  adaptive foreground (transparent)
  res/mipmap-anydpi-v26/ic_launcher.xml            adaptive icon definition
  res/values/colors.xml                            adaptive background color
"""

from collections import deque
from pathlib import Path

from PIL import Image, ImageDraw

SOURCE = Path(
    r"D:\Files\OtherProject\bgm_downloader_v6i\BgmDownloader\Resources"
    r"\Assets.xcassets\AppIcon.appiconset\icon_1024.png"
)
RES = Path(r"D:\Files\FlutterProject\BgmDownloader\android\app\src\main\res")

LEGACY_SIZES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}
ADAPTIVE_SIZES = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}
SAFE_ZONE_RATIO = 62 / 108
WHITE_THRESHOLD = 242


def strip_background(image: Image.Image) -> Image.Image:
    """Flood-fill the border-connected white background to transparent."""
    rgba = image.convert("RGBA")
    width, height = rgba.size
    pixels = rgba.load()
    visited = bytearray(width * height)
    queue: deque[tuple[int, int]] = deque()

    def is_background(x: int, y: int) -> bool:
        r, g, b, a = pixels[x, y]
        return a > 0 and min(r, g, b) >= WHITE_THRESHOLD

    def seed(x: int, y: int) -> None:
        index = y * width + x
        if not visited[index] and is_background(x, y):
            visited[index] = 1
            queue.append((x, y))

    for x in range(width):
        seed(x, 0)
        seed(x, height - 1)
    for y in range(height):
        seed(0, y)
        seed(width - 1, y)

    while queue:
        x, y = queue.popleft()
        pixels[x, y] = (255, 255, 255, 0)
        if x > 0:
            seed(x - 1, y)
        if x < width - 1:
            seed(x + 1, y)
        if y > 0:
            seed(x, y - 1)
        if y < height - 1:
            seed(x, y + 1)

    return rgba


def main() -> None:
    source = Image.open(SOURCE)
    print(f"source: {source.size} {source.mode}")

    legacy = source.convert("RGBA")
    for density, size in LEGACY_SIZES.items():
        target = RES / f"mipmap-{density}" / "ic_launcher.png"
        legacy.resize((size, size), Image.LANCZOS).save(target, optimize=True)
        print(f"wrote {target.relative_to(RES)} {size}x{size}")

        round_icon = legacy.resize((size, size), Image.LANCZOS)
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).ellipse((0, 0, size - 1, size - 1), fill=255)
        round_icon.putalpha(mask)
        round_target = RES / f"mipmap-{density}" / "ic_launcher_round.png"
        round_icon.save(round_target, optimize=True)
        print(f"wrote {round_target.relative_to(RES)} {size}x{size}")

    foreground_art = strip_background(source)
    bbox = foreground_art.getbbox()
    if bbox is None:
        raise SystemExit("background stripping removed the whole image")
    print(f"artwork bbox: {bbox}")
    foreground_art = foreground_art.crop(bbox)

    for density, canvas_size in ADAPTIVE_SIZES.items():
        safe_size = int(round(canvas_size * SAFE_ZONE_RATIO))
        scale = min(safe_size / foreground_art.width, safe_size / foreground_art.height)
        art_size = (
            max(1, int(round(foreground_art.width * scale))),
            max(1, int(round(foreground_art.height * scale))),
        )
        resized = foreground_art.resize(art_size, Image.LANCZOS)
        canvas = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
        offset = (
            (canvas_size - art_size[0]) // 2,
            (canvas_size - art_size[1]) // 2,
        )
        canvas.alpha_composite(resized, offset)
        target = RES / f"mipmap-{density}" / "ic_launcher_foreground.png"
        canvas.save(target, optimize=True)
        print(f"wrote {target.relative_to(RES)} {canvas_size}x{canvas_size}")

    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
    )
    (anydpi / "ic_launcher_round.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
    )
    print("wrote mipmap-anydpi-v26/ic_launcher.xml and ic_launcher_round.xml")

    colors = RES / "values" / "colors.xml"
    colors.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<resources>\n"
        '    <color name="ic_launcher_background">#FFFFFF</color>\n'
        "</resources>\n",
        encoding="utf-8",
    )
    print("wrote values/colors.xml")


if __name__ == "__main__":
    main()
