"""A deterministic example for workbench observe, with no I/O."""


def render_table():
    return "table"


def export_csv():
    return "csv"


def save_export():
    pass


def preview_report(export=False):
    if export:
        save_export()
    render = export_csv if export else render_table
    return render()


if __name__ == "__main__":
    preview_report()
