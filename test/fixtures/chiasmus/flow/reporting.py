from totals import combined_total, regional_totals


def empty_report():
    return {}


def prepare_report(orders, combined=False):
    if not orders:
        return empty_report()
    summarise = combined_total if combined else regional_totals
    return summarise(orders)
