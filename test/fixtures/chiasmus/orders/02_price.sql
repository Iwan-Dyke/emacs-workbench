-- Lakeflow / DLT SQL
CREATE OR REFRESH MATERIALIZED VIEW priced_lines AS
SELECT order_id, sales_day, state,
       units * unit_price - discount AS net_amount
FROM order_lines;
