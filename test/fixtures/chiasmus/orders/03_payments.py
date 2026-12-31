import dlt


@dlt.table(name="paid_orders")
def settled():
    return (dlt.read("priced_lines")
            .where("state = 'paid'")
            .select("order_id", "sales_day", "net_amount"))
