"""Passive DrawingML geometry for the Canvas preview, in 1280-wide design units."""
import re

from slide_pictures import rectangle


def literal(parent):
    """Only unmodified opaque sRGB fills. Never guess the result of a colour transform."""
    rgb = parent.find("./{*}solidFill/{*}srgbClr") if parent is not None else None
    if rgb is not None and not len(rgb) and re.fullmatch(r"[a-fA-F0-9]{6}", rgb.get("val", "")):
        return "#" + rgb.get("val")


def frame(bounds):
    """Use actual dimensions, not the often stale nominal PowerPoint format."""
    if bounds is not None:
        try:
            w, h = int(bounds.get("cx", "0")), int(bounds.get("cy", "0"))
            if 0 < h <= w <= min(2 * h, 51206400):
                return 1280 / w, round(1280 * h / w)
        except ValueError:
            pass


def element(shape, parts, dimensions):
    """Return one simple box or decline the whole drawing in favour of reflow.

    Use only the same visible text already accepted by the public reader.
    Never interpret arbitrary paths, XML fragments, fonts or effects in Emacs.
    """
    scale, height = dimensions
    props = shape.find("./{*}spPr")
    rect = rectangle(props)
    if not rect or props.find("./{*}custGeom") is not None or props.find("./{*}blipFill") is not None:
        return
    geometry = props.find("./{*}prstGeom")
    kind = geometry.get("prst") if geometry is not None else "rect"
    if kind not in ("rect", "roundRect", "ellipse") or any(abs(v) > 51206400 for v in rect):
        return
    x, y, right, bottom = (round(v * scale) for v in rect)
    if not (0 <= x < right <= 1280 and 0 <= y < bottom <= height):
        return
    if kind == "ellipse" and (right - x != bottom - y or parts):
        return
    fill = literal(props)
    result = dict(box=[x, y, right - x, bottom - y], kind=kind)
    if fill:
        result["fill"] = fill
    elif not parts or props.find("./{*}noFill") is None:
        return
    if not parts:
        return result
    if len(parts) != 1 or len(parts[0]) > 512:
        return
    paragraph = shape.find("./{*}txBody/{*}p")
    if paragraph is None:
        return
    default = paragraph.find("./{*}pPr/{*}defRPr")
    style = paragraph.find("./{*}r/{*}rPr")
    if style is None or "sz" not in style.attrib:
        style = default
    if style is None or not re.fullmatch(r"[0-9]{1,5}", style.get("sz", "")):
        return
    size = round(int(style.get("sz")) * 127 * scale)
    if not 14 <= size <= 196:
        return
    paragraph_props = paragraph.find("./{*}pPr")
    align = paragraph_props.get("algn", "l") if paragraph_props is not None else "l"
    body = shape.find("./{*}txBody/{*}bodyPr")
    anchor = body.get("anchor", "t") if body is not None else "t"
    if align not in ("ctr", "l", "r") or anchor not in ("t", "ctr", "b"):
        return
    result.update(text=parts[0], size=size, ink=literal(style) or literal(default),
                  bold=style.get("b") in ("1", "true"), align=align, anchor=anchor)
    return result
