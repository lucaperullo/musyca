"""The Musyca mark. Every logo, icon and animation shape comes from the numbers below.

One groove of three lines runs up, over, through and over again to make an m. The other letters are
cut from the same turns. After changing a number:
    python3 branding/brand.py
It writes branding/logo, branding/shape.json (read by the app and the website) and the icons that
the installers use. Needs rsvg-convert, ffmpeg, and iconutil for the macOS icon.
"""

import json
import math
import struct
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
APPLE, ANDROID = ROOT / "iphone", ROOT / "android"

# The mark, centred on a 1024 canvas. The middle line of the groove is the one that is measured
LINE, PITCH = 30, 50  # line width, and the distance from one line to the next
TURN = 96  # radius of every turn
TOP, FOOT = 330, 694  # crown of an arch, and where the legs end
SPACE = 58  # between letters

# The launch score, in seconds. The animation and the sound both follow it
SCORE = {
    "begin": .1, "drawn": 1.02,  # the groove draws the m
    "gather": 1.3, "write": 1.42,  # first launch: the m makes room, then the name appears
    "letterStep": .085, "strokeStep": .035, "letterTime": .68,
    "settled": 1.25, "rest": 1.7,  # large motion ends, earliest moment to leave
    "settledFirst": 2.45, "restFirst": 3.0,
    "lead": .14,  # first launch: the name goes before the groove
    "runOut": .36, "openFrom": .3, "leaveTime": .95,  # the groove runs out, the last arch opens
}

# Colours: top corner, middle, bottom corner. The middle one is also the launch colour
BRIGHT = ("#FF8A5C", "#FF2D55", "#B50D7C")
NIGHT = ("#3A0E2C", "#230A1C", "#120410")
PLAIN = ("#FFFFFF", "#FFFFFF", "#FFFFFF")  # lines on the bright field
GLOW = ("#FFA24F", "#FF2F5B", "#C0148F")  # lines on the night field

EDGE = LINE / 2
SHIFTS = (PITCH, 0, -PITCH)  # outer line first, seen from the first arch
OUTER = TURN + PITCH
ARCH, BOWL = TOP + TURN, FOOT - TURN  # centres of the upper and lower turns
LEFT = 512 - 3 * TURN - PITCH - EDGE
TOP_EDGE, LOW_EDGE = TOP - PITCH - EDGE, FOOT + PITCH + EDGE
MARK_BOX = (LEFT, TOP_EDGE, 1024 - 2 * LEFT, LOW_EDGE - TOP_EDGE)


def arc(cx, cy, r, start, end):
    """Cubic segments of a circle, angles in degrees, y down."""
    steps = max(1, math.ceil(abs(end - start) / 90 - 1e-9))
    out, step = [], math.radians((end - start) / steps)
    k = 4 / 3 * math.tan(step / 4) * r
    for i in range(steps):
        p, q = math.radians(start) + step * i, math.radians(start) + step * (i + 1)
        out.append([
            cx + r * math.cos(p) - k * math.sin(p), cy + r * math.sin(p) + k * math.cos(p),
            cx + r * math.cos(q) + k * math.sin(q), cy + r * math.sin(q) - k * math.cos(q),
            cx + r * math.cos(q), cy + r * math.sin(q)])
    return out


# A stroke is a start point, then lines (2 numbers) or curves (6)

def groove():
    """The m: two arches with a bowl between them."""
    x = 512 - 3 * TURN
    return [[
        [x - d, FOOT], [x - d, ARCH], *arc(x + TURN, ARCH, TURN + d, 180, 360),
        [x + 2 * TURN + d, BOWL], *arc(x + 3 * TURN, BOWL, TURN - d, 180, 0),
        [x + 4 * TURN - d, ARCH], *arc(x + 5 * TURN, ARCH, TURN + d, 180, 360),
        [x + 6 * TURN + d, FOOT]] for d in SHIFTS]


def letters():
    """u s y c a, and the right edge of the word."""
    out = []
    x = 1024 - LEFT + SPACE + EDGE
    radii = [TURN + d for d in SHIFTS]

    cx = x + OUTER  # u
    out.append([[[cx - r, TOP], [cx - r, BOWL], *arc(cx, BOWL, r, 180, 0), [cx + r, TOP]]
                for r in radii])
    x += 2 * OUTER + LINE + SPACE

    turn = (FOOT - TOP) / 4  # s
    left = x + turn + PITCH
    right = left + 26
    s = []
    for d in SHIFTS:
        a, b = turn + d, turn - d
        s.append([
            [right + 104, TOP - d], [left, TOP - d], *arc(left, TOP - d + a, a, 270, 90),
            [right, TOP + 2 * turn + d], *arc(right, TOP + 2 * turn + d + b, b, -90, 90),
            [left - 104, FOOT - d]])
    out.append(s)
    x = right + turn + PITCH + LINE + SPACE

    cx = x + OUTER  # y, its tail turning like the bowl above it
    tail = BOWL + 162
    out.append([[[cx - r, TOP], [cx - r, BOWL], *arc(cx, BOWL, r, 180, 90)] for r in radii]
               + [[[cx + r, TOP], [cx + r, tail], *arc(cx, tail, r, 0, 104)] for r in radii])
    x += 2 * OUTER + LINE + SPACE

    cx = x + OUTER  # c
    out.append([[[cx + r, ARCH + 22], [cx + r, ARCH], *arc(cx, ARCH, r, 0, -180), [cx - r, BOWL],
                 *arc(cx, BOWL, r, 180, 0), [cx + r, BOWL - 22]] for r in radii])
    x += 2 * OUTER + LINE + SPACE

    cx = x + OUTER  # a
    out.append([[[cx + r, FOOT], [cx + r, ARCH], *arc(cx, ARCH, r, 0, -180), [cx - r, BOWL],
                 *arc(cx, BOWL, r, 180, 90)] for r in radii])
    return out, cx + OUTER + EDGE


def path(stroke):
    d = f"M{stroke[0][0]:.1f} {stroke[0][1]:.1f}"
    for part in stroke[1:]:
        d += ("C" if len(part) == 6 else "L") + " ".join(f"{n:.1f}" for n in part)
    return d


def lines(strokes, paint):
    return (f'<g fill="none" stroke="{paint}" stroke-width="{LINE}" stroke-linecap="round" '
            f'stroke-linejoin="round">{"".join(f"""<path d="{path(s)}"/>""" for s in strokes)}</g>')


def ramp(name, colours, box=(0, 0, 1024, 1024), end=.7):
    x, y, w, h = box
    a, b, c = colours
    return (f'<linearGradient id="{name}" gradientUnits="userSpaceOnUse" x1="{x + w * .1:.0f}" '
            f'y1="{y:.0f}" x2="{x + w * end:.0f}" y2="{y + h:.0f}"><stop offset="0" '
            f'stop-color="{a}"/><stop offset=".5" stop-color="{b}"/>'
            f'<stop offset="1" stop-color="{c}"/></linearGradient>')


def svg(body, defs="", box="0 0 1024 1024"):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{box}">'
            f'<defs>{defs}</defs>{body}</svg>\n')


def write(target, text):
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(text)


def png(source, size):
    return subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), source],
                          check=True, capture_output=True).stdout


def shrink(body, by=.94):
    """Room around the mark inside an icon."""
    return f'<g transform="translate({512 * (1 - by):.2f} {512 * (1 - by):.2f}) scale({by})">{body}</g>'


def tile(field, paint, margin=0):
    """The app icon. macOS wants a margin around it, the others none."""
    side = 1024 - 2 * margin
    body = (f'<rect width="1024" height="1024" rx="230" fill="url(#field)"/>'
            + shrink(lines(groove(), "url(#paint)")))
    return svg(f'<g transform="translate({margin} {margin}) scale({side / 1024})">{body}</g>',
               ramp("field", field) + ramp("paint", paint, MARK_BOX))


def ico(source, target):
    pictures = [(size, png(source, size)) for size in (16, 24, 32, 48, 64, 128, 256)]
    head, data = struct.pack("<HHH", 0, 1, len(pictures)), b""
    offset = 6 + 16 * len(pictures)
    for size, picture in pictures:
        side = 0 if size == 256 else size
        head += struct.pack("<BBBBHHII", side, side, 0, 0, 1, 32, len(picture), offset + len(data))
        data += picture
    target.write_bytes(head + data)


def icns(source, target):
    with tempfile.TemporaryDirectory() as folder:
        icons = Path(folder) / "icon.iconset"
        icons.mkdir()
        for size in (16, 32, 128, 256, 512):
            (icons / f"icon_{size}x{size}.png").write_bytes(png(source, size))
            (icons / f"icon_{size}x{size}@2x.png").write_bytes(png(source, size * 2))
        subprocess.run(["iconutil", "-c", "icns", icons, "-o", target], check=True)


def tables(word, end):
    """Names and values that the launch animation needs, for both platforms."""
    numbers = {
        "line": LINE, "pitch": PITCH, "turn": TURN, "crown": TOP, "foot": FOOT,
        "top": TOP_EDGE, "base": LOW_EDGE, "left": LEFT, "right": 1024 - LEFT, "wordRight": end, **SCORE}
    colours = {"bright": BRIGHT, "night": NIGHT, "plain": PLAIN, "glow": GLOW}
    note = "// Written by branding/brand.py. Change the numbers there."

    swift = [note, "enum MarkShape {"]
    swift += [f"  static let {k}: Double = {v:.3f}" for k, v in numbers.items()]
    swift += [f"  static let {k}: [UInt32] = [{', '.join('0x' + c[1:] for c in v)}]"
              for k, v in colours.items()]
    swift += ["  /// u s y c a. Letters, then strokes: a start point, then lines (2) or curves (6)",
              "  static let letters: [[[[Double]]]] = ["]
    for letter in word:
        swift.append("    [")
        for s in letter:
            swift.append("      [")
            swift += [f"        [{', '.join(f'{n:.1f}' for n in part)}]," for part in s]
            swift.append("      ],")
        swift.append("    ],")
    write(APPLE / "App" / "MarkShape.swift", "\n".join(swift + ["  ]", "}"]) + "\n")

    java = ["package io.github.lucaperullo.musyca;", note, "final class MarkShape {",
            "  private MarkShape() {}"]
    java += [f"  static final float {k} = {v:.3f}f;" for k, v in numbers.items()]
    java += [f"  static final int[] {k} = {{{', '.join('0xff' + c[1:] for c in v)}}};"
             for k, v in colours.items()]
    java += ["  /** u s y c a. Letters, then strokes: a start point, then lines (2) or curves (6) */",
             "  static final float[][][][] letters = {"]
    for letter in word:
        strokes = ", ".join(
            "{" + ", ".join("{" + ", ".join(f"{n:.1f}f" for n in part) + "}" for part in s) + "}"
            for s in letter)
        java.append("    {" + strokes + "},")
    write(ANDROID / "src" / "MarkShape.java", "\n".join(java + ["  };", "}"]) + "\n")


def apple_icon():
    """An Icon Composer file: the groove as glass. Xcode renders every look from it.

    Its own gradients take two stops, so the bright field is a layer that the other looks hide.
    """
    icon = APPLE / "App" / "AppIcon.icon"
    assets = icon / "Assets"
    write(assets / "field.svg",
          svg('<rect width="1024" height="1024" fill="url(#field)"/>', ramp("field", BRIGHT)))
    write(assets / "groove.svg", svg(shrink(lines(groove(), "#fff"))))
    write(assets / "groove-night.svg",
          svg(shrink(lines(groove(), "url(#paint)")), ramp("paint", GLOW, MARK_BOX)))

    def colour(value):
        return "srgb:" + ",".join(
            f"{int(value[i:i + 2], 16) / 255:.5f}" for i in (1, 3, 5)) + ",1.00000"

    def field(colours):
        return {"linear-gradient": [colour(colours[0]), colour(colours[2])],
                "orientation": {"start": {"x": .3, "y": 0}, "stop": {"x": .7, "y": 1}}}

    def group(name):
        return {
            "layers": [{
                "glass": True, "name": name,
                "image-name-specializations": [
                    {"value": f"{name}.svg"},
                    {"appearance": "dark", "value": f"{name}-night.svg"}]}],
            "shadow": {"kind": "neutral", "opacity": .4}, "specular": True,
            "translucency": {"enabled": False, "value": .5}}

    write(icon / "icon.json", json.dumps({
        "fill-specializations": [
            {"value": field(BRIGHT)}, {"appearance": "dark", "value": field(NIGHT)}],
        "groups": [group("groove"), {
            "layers": [{
                "glass": False, "image-name": "field.svg", "name": "field",
                "hidden-specializations": [
                    {"value": False}, {"appearance": "dark", "value": True},
                    {"appearance": "tinted", "value": True}]}],
            "shadow": {"kind": "none", "opacity": 0}, "specular": False,
            "translucency": {"enabled": False, "value": .5}}],
        "supported-platforms": {"squares": "shared"}}, indent=2) + "\n")


def wide(value):
    """Display P3 components of an sRGB colour."""
    def bend(c):
        return c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4

    r, g, b = (bend(int(value[i:i + 2], 16) / 255) for i in (1, 3, 5))
    mixed = (.8224622 * r + .1775380 * g, .0331942 * r + .9668058 * g,
             .0170608 * r + .0723974 * g + .9105199 * b)
    return [c * 12.92 if c <= .0031308 else 1.055 * c ** (1 / 2.4) - .055 for c in mixed]


def launch_colour():
    """The flat colour iOS shows before the app draws. The animation starts from the same one.

    The system screen reads the numbers as Display P3 whatever the file says, so they are given
    in that space. As sRGB the pink came out too strong and jumped when the animation took over.
    """
    def entry(value):
        parts = zip(("red", "green", "blue"), wide(value))
        return {"idiom": "universal", "color": {"color-space": "display-p3", "components": {
            "alpha": "1.000", **{n: f"{c:.4f}" for n, c in parts}}}}

    dark = {**entry(NIGHT[1]), "appearances": [{"appearance": "luminosity", "value": "dark"}]}
    write(APPLE / "App" / "Assets.xcassets" / "LaunchField.colorset" / "Contents.json", json.dumps(
        {"colors": [entry(BRIGHT[1]), dark], "info": {"author": "xcode", "version": 1}},
        indent=2) + "\n")


def android_icon():
    """An adaptive icon, its themed version and the launch colours."""
    res = ANDROID / "res"
    space = 'xmlns:android="http://schemas.android.com/apk/res/android"'
    size = ('android:width="108dp" android:height="108dp" '
            'android:viewportWidth="108" android:viewportHeight="108"')
    by = 58 / (1024 - 2 * LEFT)  # inside the part that every launcher shape keeps
    move = 54 - 512 * by
    strokes = "".join(
        f'\n  <path android:pathData="{path(s)}" android:strokeColor="#FFFFFF" '
        f'android:strokeWidth="{LINE}" android:strokeLineCap="round"/>'
        for s in groove())
    write(res / "drawable" / "appicon_front.xml",
          f'<vector {space} {size}>\n <group android:translateX="{move:.3f}" '
          f'android:translateY="{move:.3f}" android:scaleX="{by:.5f}" android:scaleY="{by:.5f}">'
          f'{strokes}\n </group>\n</vector>\n')
    stops = "".join(f'\n    <item android:offset="{o}" android:color="{c}"/>'
                    for o, c in zip((0, .5, 1), BRIGHT))
    write(res / "drawable" / "appicon_back.xml",
          f'<vector {space} xmlns:aapt="http://schemas.android.com/aapt" {size}>\n'
          f' <path android:pathData="M0 0H108V108H0Z">\n  <aapt:attr name="android:fillColor">\n'
          f'   <gradient android:type="linear" android:startX="28" android:startY="16" '
          f'android:endX="72" android:endY="92">{stops}\n   </gradient>\n  </aapt:attr>\n </path>\n'
          f'</vector>\n')
    write(res / "drawable" / "appicon.xml",
          f'<adaptive-icon {space}>\n <background android:drawable="@drawable/appicon_back"/>\n'
          f' <foreground android:drawable="@drawable/appicon_front"/>\n'
          f' <monochrome android:drawable="@drawable/appicon_front"/>\n</adaptive-icon>\n')
    write(res / "values" / "colors.xml",
          f'<resources>\n <color name="app">#0b0b0c</color>\n'
          f' <color name="launch">{NIGHT[1]}</color>\n</resources>\n')


def main():
    word, end = letters()
    tables(word, end)
    apple_icon()
    launch_colour()
    android_icon()
    logo = HERE / "logo"
    write(logo / "icon.svg", tile(BRIGHT, PLAIN))
    write(logo / "icon-dark.svg", tile(NIGHT, GLOW))
    write(logo / "icon-mac.svg", tile(BRIGHT, PLAIN, 100))
    write(logo / "mark.svg", svg(lines(groove(), "url(#paint)"), ramp("paint", GLOW, MARK_BOX),
                                 f"{LEFT:.0f} {TOP_EDGE} {1024 - 2 * LEFT:.0f} {LOW_EDGE - TOP_EDGE}"))
    low = max(p[-1] for letter in word for s in letter for p in s) + EDGE
    box = (LEFT, TOP_EDGE, end - LEFT, low - TOP_EDGE)
    view = " ".join(f"{n:.0f}" for n in (box[0] - 10, box[1] - 10, box[2] + 20, box[3] + 20))
    strokes = groove() + [s for letter in word for s in letter]
    write(logo / "wordmark.svg", svg(lines(strokes, "url(#paint)"), ramp("paint", GLOW, box, .95), view))
    write(logo / "wordmark-white.svg", svg(lines(strokes, "#fff"), box=view))

    def tidy(letter):
        return [[[round(n, 1) for n in part] for part in stroke] for stroke in letter]

    write(HERE / "shape.json", json.dumps({
        "line": LINE, "pitch": PITCH, "turn": TURN, "crown": TOP, "foot": FOOT, "top": TOP_EDGE,
        "base": LOW_EDGE, "left": LEFT, "right": 1024 - LEFT, "wordRight": round(end, 1),
        "wordLow": round(low, 1), "score": SCORE,
        "colours": {"bright": BRIGHT, "night": NIGHT, "plain": PLAIN, "glow": GLOW},
        "letters": [tidy(letter) for letter in word]}, separators=(",", ":")) + "\n")

    # A plain script, so the page also opens straight from a folder
    site = ROOT / "website"
    write(site / "shape.js", "window.MUSYCA = " + (HERE / "shape.json").read_text().strip() + ";\n")
    write(site / "icon.svg", tile(BRIGHT, PLAIN))

    # Where the installers look for the icon
    build = ROOT / "desktop" / "build"
    (build / "icons").mkdir(parents=True, exist_ok=True)
    (build / "icon.png").write_bytes(png(logo / "icon.svg", 512))
    for size in (16, 32, 48, 64, 128, 256, 512):
        (build / "icons" / f"{size}x{size}.png").write_bytes(png(logo / "icon.svg", size))
    ico(logo / "icon.svg", build / "icon.ico")
    icns(logo / "icon-mac.svg", build / "icon.icns")


if __name__ == "__main__":
    main()
