from regions import region_code


def group_orders(orders):
    groups = {}
    for name, units in orders:
        groups.setdefault(region_code(name), []).append(units)
    return groups
