from grouping import group_orders


def combined_total(orders):
    return {"all": sum(units for _, units in orders)}


def regional_totals(orders):
    groups = group_orders(orders)
    return {region: sum(units) for region, units in groups.items()}
