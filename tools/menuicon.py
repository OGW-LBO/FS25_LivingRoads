# Tab icon of the waypoint page: a white map pin on transparent ground, like the glyphs
# of the game's own menu tabs. Drawn four times larger and scaled down for smooth edges.
import sys
from PIL import Image, ImageDraw

SIZE = 256
SCALE = 4


def draw_pin(size):
    image = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(image)
    cx = size * 0.5
    cy = size * 0.38
    radius = size * 0.27
    tip = size * 0.90
    draw.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=255)
    # the flanks meet the circle where their tangent points are
    draw.polygon([(cx - radius * 0.86, cy + radius * 0.52), (cx + radius * 0.86, cy + radius * 0.52), (cx, tip)], fill=255)
    hole = radius * 0.42
    draw.ellipse((cx - hole, cy - hole, cx + hole, cy + hole), fill=0)
    return image


def main(path):
    alpha = draw_pin(SIZE * SCALE).resize((SIZE, SIZE), Image.LANCZOS)
    icon = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
    icon.putalpha(alpha)
    icon.save(path, pixel_format="DXT5")
    preview = Image.new("RGBA", (SIZE, SIZE), (40, 40, 40, 255))
    preview.alpha_composite(icon)
    preview.save(path.replace(".dds", "_preview.png"))


main(sys.argv[1])
