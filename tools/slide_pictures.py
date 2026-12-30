"""Bounded, passive picture previews for OOXML slides. No renderer or network."""
import re
import struct
import zlib
from zipfile import BadZipFile

MAX_PICTURE = 12 * 1024 * 1024
MAX_TOTAL = 64 * 1024 * 1024
MAX_PICTURES = 128


def dimensions(data, kind):
    """Check the PNG header or JPEG frame before handing bytes to Emacs."""
    if kind == "png":
        if (data.startswith(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR") and len(data) >= 57
                and b"IDAT" in data and b"\0\0\0\0IEND\xaeB\x60\x82" in data
                and zlib.crc32(data[12:29]) == int.from_bytes(data[29:33], "big")):
            return struct.unpack_from(">II", data, 16)
    elif data.startswith(b"\xff\xd8") and b"\xff\xda" in data and b"\xff\xd9" in data:
        pos = 2
        while pos + 9 <= len(data) and data[pos] == 255:
            marker = data[pos + 1]
            size = int.from_bytes(data[pos + 2:pos + 4], "big")
            if size < 2 or pos + 2 + size > len(data) or marker in (0xDA, 0xD9):
                break
            if marker in (0xC0, 0xC1, 0xC2) and size >= 8:
                height, width = struct.unpack_from(">HH", data, pos + 5)
                return width, height
            pos += 2 + size
    return 0, 0


def rectangle(props):
    """Return slide coordinates for an ordinary unrotated shape, or unknown."""
    transform = props.find("./{*}xfrm") if props is not None else None
    if transform is None or transform.get("rot", "0") != "0":
        return None
    offset, extent = transform.find("./{*}off"), transform.find("./{*}ext")
    if offset is None or extent is None:
        return None
    try:
        x, y = int(offset.attrib["x"]), int(offset.attrib["y"])
        w, h = int(extent.attrib["cx"]), int(extent.attrib["cy"])
        if w > 0 and h > 0:
            return x, y, x + w, y + h
    except (KeyError, ValueError):
        pass
    return None


def visible_picture(shape, bounds, above):
    """Never substitute the full image for a clipped, masked or covered one."""
    fill = shape.find("./{*}blipFill")
    if fill is None:
        return None
    blip = fill.find("./{*}blip")
    if blip is None or any(k.endswith("}link") for k in blip.attrib):
        return None
    if any(item.tag.rsplit("}", 1)[-1] != "extLst" for item in blip):
        return None
    if fill.find("./{*}tile") is not None:
        return None
    for crop in (fill.find("./{*}srcRect"), fill.find("./{*}stretch/{*}fillRect")):
        if crop is not None and any(v != "0" for v in crop.attrib.values()):
            return None
    props = shape.find("./{*}spPr")
    if props is None or props.find("./{*}custGeom") is not None:
        return None
    geometry = props.find("./{*}prstGeom")
    if geometry is not None and geometry.get("prst") != "rect":
        return None
    if unobscured(props, bounds, above):
        return next((v for k, v in blip.items() if k.endswith("}embed")), None)


def unobscured(props, bounds, above):
    """Verify a picture or chart rectangle is inside the slide and uncovered."""
    rect = rectangle(props)
    if rect is None or bounds is None:
        return None
    x, y, right, bottom = rect
    try:
        if x < 0 or y < 0 or right > int(bounds.attrib["cx"]) or bottom > int(bounds.attrib["cy"]):
            return None
    except (KeyError, ValueError):
        return None
    # PowerPoint can cover part of a picture with a later shape. When we
    # cannot prove separation, leave compositing to the trusted renderer.
    for other in above:
        front = rectangle(other.find("./{*}spPr"))
        if front is None or (front[0] < right and front[1] < bottom
                             and front[2] > x and front[3] > y):
            return None
    return True


class Pictures:
    """One private preview stage, with a bounded budget shared by all visible pages."""

    def __init__(self, folder):
        self.folder = folder
        self.remaining = MAX_TOTAL
        self.files = {}

    def copy(self, archive, target):
        """Return a generated basename only. Never extract using a ZIP member path."""
        match = re.fullmatch(r"(?:\.\./|/ppt/)media/([^/\\:?#]+\.(png|jpe?g))", target, re.I)
        if not match:
            return None
        name = "ppt/media/" + match[1]
        if name in self.files:
            return self.files[name]
        if len(self.files) >= MAX_PICTURES:
            return None
        self.files[name] = None
        try:
            item = archive.getinfo(name)
            if not 0 < item.file_size <= min(MAX_PICTURE, self.remaining):
                return None
            self.remaining -= item.file_size
            data = archive.read(item)
            kind = match[2].lower()
            width, height = dimensions(data, kind)
            if not (0 < width <= 8192 and 0 < height <= 8192 and width * height <= 16_777_216):
                return None
            label = f"art-{len(self.files)}.{kind}"
            with (self.folder / label).open("xb") as output:
                output.write(data)
            self.files[name] = label
            return label
        except (BadZipFile, KeyError, OSError, RuntimeError, zlib.error):
            # A corrupt or missing asset must not discard the readable slide.
            return None
