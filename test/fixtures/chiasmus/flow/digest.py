"""Two local starts and two outputs, sharing a call into totals.py."""

from totals import regional_totals


def morning_digest(orders):
    return build_digest(orders, compact=True)


def weekly_digest(orders):
    return build_digest(orders, compact=False)


def build_digest(orders, compact):
    totals = regional_totals(orders)
    return format_digest(totals, compact)


def format_digest(totals, compact):
    renderer = compact_rows if compact else detailed_rows
    return renderer(totals)


def compact_rows(totals):
    return [f"{region}: {count}" for region, count in totals.items()]


def detailed_rows(totals):
    return [f"Region {region} received {count} units" for region, count in totals.items()]


if __name__ == "__main__":
    assert morning_digest([("North", 3), ("NORTH", 2)]) == ["north: 5"]
