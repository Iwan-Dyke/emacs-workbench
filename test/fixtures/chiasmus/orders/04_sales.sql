-- Reporting views outside the managed pipeline
CREATE OR REPLACE VIEW daily_sales AS
SELECT sales_day, sum(net_amount) AS revenue
FROM paid_orders
GROUP BY sales_day;

CREATE OR REPLACE VIEW order_counts AS
SELECT sales_day, count(*) AS orders
FROM order_lines
GROUP BY sales_day;
