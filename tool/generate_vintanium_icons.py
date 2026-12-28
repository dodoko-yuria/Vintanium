import argparse
import math
import shutil
from pathlib import Path

from PIL import Image, ImageOps

DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
RESAMPLE = Image.Resampling.LANCZOS


def save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG", optimize=True)


def scale_launcher_foreground(foreground, alpha):
    bounds = alpha.getbbox()
    if bounds is None:
        raise ValueError("The icon has no foreground")
    mark = foreground.crop(bounds)
    size = (round(mark.width * .78), round(mark.height * .78))
    mark = mark.resize(size, RESAMPLE)
    center_x = (bounds[0] + bounds[2]) / 2
    center_y = (bounds[1] + bounds[3]) / 2
    position = (round(center_x - mark.width / 2), round(center_y - mark.height / 2))
    canvas = Image.new("RGBA", foreground.size)
    canvas.alpha_composite(mark, position)
    return canvas


def outline_path(alpha):
    mask = alpha.resize((384, 384), RESAMPLE).point(lambda p: 255 if p >= 128 else 0)
    width, height = mask.size
    pixels = mask.load()
    edges = {}

    def add(a, b):
        edges.setdefault(a, []).append(b)

    for y in range(height):
        for x in range(width):
            if not pixels[x, y]:
                continue
            if y == 0 or not pixels[x, y - 1]:
                add((x, y), (x + 1, y))
            if x == width - 1 or not pixels[x + 1, y]:
                add((x + 1, y), (x + 1, y + 1))
            if y == height - 1 or not pixels[x, y + 1]:
                add((x + 1, y + 1), (x, y + 1))
            if x == 0 or not pixels[x - 1, y]:
                add((x, y + 1), (x, y))

    def area(points):
        return abs(sum(a[0] * b[1] - b[0] * a[1]
                       for a, b in zip(points, points[1:]))) / 2

    contours = []
    while edges:
        start = next(iter(edges))
        points = [start]
        current = start
        while current in edges:
            options = edges[current]
            current = options.pop()
            if not options:
                del edges[points[-1]]
            points.append(current)
            if current == start:
                break
        if len(points) > 3 and points[-1] == start:
            contours.append(points)
    if not contours:
        raise ValueError("No icon outline")
    contour = max(contours, key=area)

    def simplify(points, tolerance=0.65):
        if len(points) < 3:
            return points
        a, b = points[0], points[-1]
        dx, dy = b[0] - a[0], b[1] - a[1]
        length = math.hypot(dx, dy)
        distances = [
            abs(dy * p[0] - dx * p[1] + b[0] * a[1] - b[1] * a[0]) / length
            if length else math.hypot(p[0] - a[0], p[1] - a[1])
            for p in points
        ]
        index = max(range(len(points)), key=distances.__getitem__)
        if distances[index] <= tolerance:
            return [a, b]
        return simplify(points[:index + 1])[:-1] + simplify(points[index:])

    half = len(contour) // 2
    points = simplify(contour[:half + 1])[:-1] + simplify(contour[half:])
    scale = 512 / width
    return "M" + " L".join(f"{x * scale:.1f},{y * scale:.1f}" for x, y in points[:-1]) + " Z"


def generate(root, source=None):
    graphics = root / "assets/graphics"
    graphics.mkdir(parents=True, exist_ok=True)
    canonical = graphics / "vintanium-source.webp"
    if source and source.resolve() != canonical.resolve():
        shutil.copyfile(source, canonical)
    with Image.open(canonical) as original:
        image = original.convert("RGB")
    if image.width != image.height:
        raise ValueError("The source icon must be square")

    alpha = image.getchannel("R").point(lambda p: max(0, min(255, (p - 76) * 255 / 84)))
    foreground = image.convert("RGBA")
    foreground.putalpha(alpha)
    monochrome = Image.new("RGBA", image.size, (255, 255, 255, 0))
    monochrome.putalpha(alpha)
    for name, size in (("icon.png", 1024), ("icon-512x512.png", 512), ("icon_small.png", 128)):
        save(image.resize((size, size), RESAMPLE), graphics / name)
    launcher_foreground = scale_launcher_foreground(foreground, alpha)
    launcher_monochrome = Image.new("RGBA", image.size, (255, 255, 255, 0))
    launcher_monochrome.putalpha(launcher_foreground.getchannel("A"))
    launcher = Image.new("RGBA", image.size, (58, 35, 27, 255))
    launcher.alpha_composite(launcher_foreground)
    launcher = launcher.convert("RGB")
    save(launcher.resize((1024, 1024), RESAMPLE), graphics / "icon_launcher.png")
    save(launcher_foreground.resize((1024, 1024), RESAMPLE), graphics / "icon_foreground.png")
    save(launcher_monochrome.resize((1024, 1024), RESAMPLE), graphics / "icon_monochrome.png")

    path = outline_path(alpha)
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">'
        '<defs><linearGradient id="gold" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop stop-color="#f8dca8"/><stop offset="1" stop-color="#c59a62"/>'
        '</linearGradient></defs><path fill="#3a231b" d="M0 0h512v512H0z"/>'
        f'<path fill="url(#gold)" d="{path}"/></svg>\n'
    )
    (graphics / "icon.svg").write_text(svg, encoding="utf-8")

    res = root / "android/app/src/main/res"
    bounds = alpha.point(lambda p: 255 if p >= 128 else 0).getbbox()
    if bounds is None:
        raise ValueError("The icon has no foreground")
    mark = monochrome.crop(bounds)
    for density, multiplier in DENSITIES.items():
        legacy = round(48 * multiplier)
        adaptive = round(108 * multiplier)
        notification = round(24 * multiplier)
        mipmap = res / ("mipmap-" + density)
        save(launcher.resize((legacy, legacy), RESAMPLE), mipmap / "ic_launcher.png")
        save(launcher_foreground.resize((adaptive, adaptive), RESAMPLE), mipmap / "ic_launcher_foreground.png")
        save(launcher_monochrome.resize((adaptive, adaptive), RESAMPLE), mipmap / "ic_launcher_monochrome.png")
        glyph = ImageOps.contain(mark, (round(notification * .78), round(notification * .78)), RESAMPLE)
        canvas = Image.new("RGBA", (notification, notification))
        canvas.alpha_composite(glyph, ((notification - glyph.width) // 2, (notification - glyph.height) // 2))
        save(canvas, res / ("drawable-" + density) / "ic_notification.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--source", type=Path)
    args = parser.parse_args()
    generate(args.root, args.source)
