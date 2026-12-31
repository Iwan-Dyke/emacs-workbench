# A scheduled PySpark job outside the managed pipeline.
lines = spark.read.table("raw.orders").select(
    "order_id", "sales_day", "state",
    "units", "unit_price", "discount"
)
lines.write.mode("overwrite").saveAsTable("order_lines")
