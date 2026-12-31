"""Exercise the real Data Flow reader on synthetic, saved source only."""
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
ORDERS = ROOT / "test/fixtures/chiasmus/orders"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools/chiasmus/lineage"))
import read


def lineage_snapshot(**inputs):
    return read.assemble([dict(path=path, content=text) for path, text in inputs.items()], 0)


def edges(model, key="datasets"):
    graph = model[key]
    names = [row[2] for row in graph["nodes"]]
    return {(names[a], names[b]) for a, b in graph["edges"]}


class PipelineReader(unittest.TestCase):
    def test_scoped_ctes_aliases_join_keys_and_quoted_semicolons(self):
        data = lineage_snapshot(**{"a.sql": """
        -- SELECT * FROM untrusted;
        CREATE VIEW fees AS
        WITH t AS (SELECT gross, tax, id FROM billing.sales WHERE currency = 'a;b'),
             unused AS (SELECT id FROM old_sales)
        SELECT t.gross - t.tax AS net FROM t JOIN regions AS r ON t.id=r.id;
        INSERT INTO report BY NAME SELECT SUM(net) AS total FROM fees;"""})
        self.assertEqual(edges(data), {("billing.sales", "fees"), ("regions", "fees"), ("fees", "report")})
        self.assertEqual(edges(data, "columns"), {("billing.sales.gross", "fees.net"),
                                                 ("billing.sales.tax", "fees.net"),
                                                 ("fees.net", "report.total")})
        self.assertEqual(data["partial"], 0)

    def test_insert_keeps_the_nearest_cte_even_with_a_conflicting_view(self):
        prefix = "WITH Prep AS (SELECT amount FROM raw_orders) "
        for query in (prefix + "INSERT INTO sales SELECT amount FROM prep",
                      "INSERT INTO sales " + prefix + "SELECT amount FROM prep",
                      prefix + "INSERT INTO sales WITH prep AS (SELECT amount FROM refunds) "
                               "SELECT amount FROM prep"):
            with self.subTest(query=query):
                data = lineage_snapshot(**{"other.sql": "CREATE VIEW prep AS SELECT amount FROM other_orders",
                                           "job.sql": query})
                source = "refunds" if "refunds" in query else "raw_orders"
                self.assertEqual(edges(data), {("other_orders", "prep"), (source, "sales")})
                self.assertFalse(edges(data, "columns") & {("prep.amount", "sales.amount")})

    def test_insert_needs_name_evidence_for_destination_fields(self):
        for prefix in ("INSERT INTO ledger", "INSERT OVERWRITE TABLE ledger", "INSERT INTO ledger(a)"):
            with self.subTest(prefix=prefix):
                data = lineage_snapshot(**{"a.sql": prefix + " SELECT amount AS gross FROM orders"})
                self.assertEqual(edges(data), {("orders", "ledger")})
                self.assertFalse(data["columns"]["nodes"])
                self.assertEqual(data["partial"], 1)
        data = lineage_snapshot(**{"a.sql": """WITH prep AS (SELECT price AS amount FROM raw)
            INSERT INTO ledger BY NAME SELECT amount AS gross FROM prep"""})
        self.assertEqual(edges(data, "columns"), {("raw.price", "ledger.gross")})
        self.assertEqual(data["partial"], 0)

    def test_legacy_live_modern_stream_and_lakeflow_alias(self):
        data = lineage_snapshot(**{"a.sql": """CREATE OR REFRESH STREAMING LIVE TABLE bronze AS
           SELECT id FROM STREAM(raw.events);
           CREATE OR REFRESH MATERIALIZED VIEW silver AS SELECT id FROM LIVE.bronze;""",
                           "b.py": """from pyspark import pipelines as pipeline
@pipeline.materialized_view
def gold():
    return spark.readStream.table("silver").select("id")
""", "c.sql": "CREATE VIEW ordinary AS SELECT id FROM live.silver"})
        self.assertEqual(edges(data), {("raw.events", "bronze"), ("bronze", "silver"),
                                       ("silver", "gold"), ("live.silver", "ordinary")})
        self.assertIn(("silver.id", "gold.id"), edges(data, "columns"))
        self.assertEqual(data["kinds"][:4], ["DLT SQL", "DLT SQL", "DLT Python", "SQL"])

    def test_plain_python_function_and_literal_sql(self):
        data = lineage_snapshot(**{"job.py": """def run():
    unused = spark.table("unused")
    src = spark.sql("SELECT a, b FROM src")
    src.select((F.col("a") + F.col("b")).alias("amount")).write.saveAsTable("staged")
pd.read_sql("SELECT amount AS cost FROM staged", conn).to_sql("totals", conn, schema="mart")
spark.sql("CREATE VIEW sales AS SELECT cost FROM mart.totals")
"""})
        self.assertEqual(edges(data), {("src", "staged"), ("staged", "mart.totals"), ("mart.totals", "sales")})
        self.assertEqual(edges(data, "columns"), {("src.a", "staged.amount"), ("src.b", "staged.amount"),
                                                 ("staged.amount", "mart.totals.cost"),
                                                 ("mart.totals.cost", "sales.cost")})
        self.assertEqual(data["datasets"]["nodes"][0][1:], [3, "staged", "definition", 4])

    def test_annotated_bindings_are_shared_by_jobs_and_managed_functions(self):
        data = lineage_snapshot(**{"job.py": """x = spark.table("old")
x: DataFrame = spark.table("new")
x: DataFrame
x.select("amount").write.saveAsTable("total")
@dlt.table
def managed():
    x: DataFrame = spark.table("local")
    x: DataFrame
    return x.select("amount")
x.write.saveAsTable("archive")"""})
        self.assertEqual(edges(data), {("new", "total"), ("local", "managed"), ("new", "archive")})
        self.assertEqual(edges(data, "columns"), {("new.amount", "total.amount"),
                                                 ("local.amount", "managed.amount")})
        self.assertEqual(data["partial"], 0)

    def test_unknown_replacements_invalidate_the_old_binding(self):
        for update in ("x: DataFrame = lookup()", "x = lookup()", "x, y = lookup()",
                       "x += unknown", "del x", "if cond: x = lookup()"):
            with self.subTest(update=update):
                data = lineage_snapshot(**{"job.py": f"""x = spark.table("old")
{update}
x.write.saveAsTable("total")"""})
                self.assertFalse(edges(data))
                self.assertGreater(data["partial"], 0)

    def test_spark_alias_resolves_the_qualifier_only_on_its_own_frame(self):
        data = lineage_snapshot(**{
            "source.sql": "CREATE VIEW orders AS SELECT price AS amount FROM raw",
            "job.py": """orders = spark.table("orders")
o = orders.alias("O")
o.select("o.amount", F.col("o.amount").alias("gross")).write.saveAsTable("sales")
o.select(F.col("o.shipping.city").alias("town")).createTempView("addresses")
orders.select(F.col("o.amount").alias("nested")).write.saveAsTable("other")"""})
        self.assertEqual(edges(data, "columns"), {
            ("raw.price", "orders.amount"), ("orders.amount", "sales.amount"),
            ("orders.amount", "sales.gross"), ("orders.shipping.city", "addresses.town"),
            ("orders.o.amount", "other.nested")})
        self.assertEqual(data["partial"], 0)

    def test_spark_qualifiers_require_a_literal_alias(self):
        data = lineage_snapshot(**{"job.py": """src = spark.table("orders")
src.alias("o").select(F.col("o.price")).write.saveAsTable("known")
src.alias(var).select(F.col("o.price")).write.saveAsTable("uncertain")"""})
        self.assertEqual(edges(data), {("orders", "known"), ("orders", "uncertain")})
        self.assertEqual(edges(data, "columns"), {("orders.price", "known.price")})
        self.assertEqual(data["partial"], 1)

    def test_position_based_spark_write_does_not_change_other_uses(self):
        data = lineage_snapshot(**{"job.py": """orders = spark.table("orders").select("price")
orders.write.mode("append").insertInto("ledger")
orders.write.saveAsTable("archive")"""})
        self.assertEqual(edges(data), {("orders", "ledger"), ("orders", "archive")})
        self.assertEqual(edges(data, "columns"), {("orders.price", "archive.price")})
        self.assertEqual(data["partial"], 1)

    def test_exported_notebook_preserves_line_numbers(self):
        data = lineage_snapshot(**{"a.py": """# Databricks notebook source
# MAGIC %md
# MAGIC SELECT * FROM nope
# COMMAND ----------
# MAGIC %sql
# MAGIC CREATE VIEW prep AS SELECT id FROM customers;
# COMMAND ----------
@dlt.table
def joined():
    return dlt.read_stream("prep").select("id")
"""})
        self.assertEqual(edges(data), {("customers", "prep"), ("prep", "joined")})
        self.assertEqual([row[1] for row in data["datasets"]["nodes"][:2]], [6, 8])

    def test_notebook_cells_share_frames_and_pipeline_aliases_in_source_order(self):
        data = lineage_snapshot(**{"job.py": """# Databricks notebook source
from pyspark import pipelines as pipes
raw = spark.table("orders")
# COMMAND ----------
# MAGIC %sql
# MAGIC CREATE VIEW dashboard AS SELECT id FROM totals
# COMMAND ----------
# MAGIC %md
# MAGIC raw = spark.table("ignored")
# COMMAND ----------
raw.select("id").write.saveAsTable("prep")
# COMMAND ----------
@pipes.materialized_view
def totals():
    return spark.table("prep").select("id")
"""})
        self.assertEqual(edges(data), {("orders", "prep"), ("prep", "totals"), ("totals", "dashboard")})
        self.assertEqual(data["datasets"]["nodes"][1:3], [
            [0, 3, "prep", "definition", 11], [0, 13, "totals", "definition", 15]])
        self.assertEqual(data["partial"], 0)

    def test_python_magic_and_file_and_function_scope(self):
        data = lineage_snapshot(**{"a.sql": """-- Databricks notebook source
-- MAGIC %python
-- MAGIC import dlt as pipeline
-- MAGIC raw = spark.table("orders")
-- COMMAND ----------
-- MAGIC %python
-- MAGIC def nested():
-- MAGIC     raw = spark.table("other")
-- MAGIC     raw.write.saveAsTable("other_archive")
-- MAGIC raw.write.saveAsTable("archive")
""", "b.py": """raw.write.saveAsTable("leak")
@pipeline.table
def ignored():
    return spark.table("elsewhere")
"""})
        self.assertEqual(edges(data), {("orders", "archive"), ("other", "other_archive")})
        self.assertEqual(data["partial"], 1)

    def test_notebook_names_can_be_shadowed_and_imported_again(self):
        data = lineage_snapshot(**{"job.py": """# Databricks notebook source
import dlt as pipeline
raw = spark.table("global_orders")
# COMMAND ----------
@pipeline.table
def local(raw):
    return raw.select("price")
pipeline = other
@pipeline.table
def ignored():
    return raw
import dlt as pipeline
@pipeline.table
def archived():
    return raw
"""})
        self.assertEqual(edges(data), {("global_orders", "archived")})
        self.assertEqual(data["partial"], 1)

    def test_opaque_cells_discard_stale_bindings_only_in_their_file(self):
        for cell in ("raw = bad(", "# MAGIC %run ./other_notebook"):
            with self.subTest(cell=cell):
                data = lineage_snapshot(**{"a.py": f"""# Databricks notebook source
raw = spark.table("old")
# COMMAND ----------
{cell}
# COMMAND ----------
raw.write.saveAsTable("stale")
""", "b.py": "spark.table('clean').write.saveAsTable('fresh')"})
                self.assertEqual(edges(data), {("clean", "fresh")})
                self.assertEqual(data["partial"], 2)
                self.assertNotIn("other_notebook", json.dumps(data))

    def test_multiple_writers_and_dynamic_names_are_possible_only(self):
        data = lineage_snapshot(**{"a.sql": """CREATE TABLE temp AS SELECT id FROM a;
CREATE TABLE temp AS SELECT id FROM b; CREATE VIEW sink AS SELECT id FROM temp;""",
                           "b.py": 'spark.table(f"secret_{suffix}").write.saveAsTable("target")'})
        self.assertEqual(edges(data), {("a", "temp"), ("b", "temp")})
        self.assertEqual(data["ambiguous"], 1)
        self.assertEqual([row[3] for row in data["datasets"]["possible"]],
                         ["multiple-writers", "multiple-writers", "dynamic-input"])
        self.assertNotIn(("temp.id", "sink.id"), edges(data, "columns"))
        self.assertNotIn("secret_", json.dumps(data))
        self.assertGreater(data["partial"], 0)

    def test_unknown_bindings_never_fabricate_columns(self):
        for sql in ("SELECT * FROM a", "SELECT a.id, b.id FROM a JOIN b ON a.k=b.k",
                    "SELECT id FROM a JOIN b ON a.k=b.k", "SELECT q*p FROM a",
                    "SELECT x FROM IDENTIFIER(:name)", "INSERT INTO result(x) SELECT y FROM a"):
            with self.subTest(sql=sql):
                data = lineage_snapshot(**{"q.sql": sql})
                self.assertEqual(edges(data, "columns"), set())
                self.assertGreater(data["partial"], 0)
                self.assertNotIn("_col_", json.dumps(data))

    def test_invalid_source_does_not_erase_verified_work(self):
        data = lineage_snapshot(**{"bad.py": "invalid(", "good.sql": """BAD ??; SELECT x FROM a;
             CREATE VIEW report AS SELECT x FROM q;"""})
        self.assertEqual(edges(data), {("a", "Query"), ("q", "report")})
        self.assertGreaterEqual(data["partial"], 2)


class PipelineCli(unittest.TestCase):
    def setUp(self):
        repo = tempfile.TemporaryDirectory()
        self.addCleanup(repo.cleanup)
        self.project = Path(repo.name)
        subprocess.run(["git", "init", "-q"], cwd=self.project, check=True)

    def scan_lineage(self, *args, exclude=""):
        subprocess.run(["git", "add", "."], cwd=self.project, check=True)
        return subprocess.run([str(ROOT / "bin/workbench"), "trace", "--lineage", *args],
                              input=exclude, cwd=self.project, capture_output=True, text=True, timeout=25)

    def test_order_trial_both_entry_languages_and_input_hashes(self):
        for item in ORDERS.iterdir():
            (self.project / item.name).write_bytes(item.read_bytes())
        results = []
        for entry in ("02_price.sql", "03_payments.py"):
            run = self.scan_lineage("--source", entry)
            self.assertEqual(run.returncode, 0, run.stderr)
            results.append(json.loads(run.stdout))
        self.assertEqual(*results)
        model = results[0]
        self.assertEqual(model["kind"], "lineage")
        self.assertEqual(model["partial"], 0)
        self.assertEqual(len(model["kinds"]), 6)
        self.assertEqual(model["hashes"], [sha256((ORDERS / p).read_bytes()).hexdigest() for p in model["scope"]])
        self.assertEqual(edges(model), {("raw.orders", "order_lines"), ("order_lines", "priced_lines"),
                                        ("priced_lines", "paid_orders"), ("paid_orders", "daily_sales"),
                                        ("order_lines", "order_counts")})
        columns = edges(model, "columns")
        self.assertEqual({a for a, b in columns if b == "priced_lines.net_amount"},
                         {"order_lines.units", "order_lines.unit_price", "order_lines.discount"})
        self.assertIn(("paid_orders.net_amount", "daily_sales.revenue"), columns)
        self.assertNotIn(("priced_lines.net_amount", "order_counts.orders"), columns)
        self.assertEqual(model["datasets"]["nodes"][0][1], 2)

    def test_mixed_case_extensions_keep_saved_paths_and_query_lines(self):
        (self.project / "Stage.Py").write_text('spark.table("raw").createOrReplaceTempView("stage")')
        (self.project / "Final.SQL").write_bytes(
            b"\xef\xbb\xbf-- export\r\nCREATE VIEW final_sales AS SELECT id FROM stage;\r\n")
        (self.project / "private.SQL").write_text("SELECT id FROM secret")
        run = self.scan_lineage("--source", "Final.SQL")
        self.assertEqual(run.returncode, 0, run.stderr)
        model = json.loads(run.stdout)
        self.assertEqual(set(model["scope"]), {"Stage.Py", "Final.SQL"})
        self.assertEqual(edges(model), {("raw", "stage"), ("stage", "final_sales")})
        self.assertIn([model["scope"].index("Final.SQL"), 2, "final_sales", "definition", 2],
                      model["datasets"]["nodes"])

    def test_exclusions_and_no_project_execution_or_private_diagnostics(self):
        marker = self.project / "marker"
        (self.project / "sqlglot.py").write_text(f"open({str(marker)!r}, 'w').close()")
        for name in ("secret.sql", "excluded.sql", "private.sql"):
            (self.project / name).write_text("SELECT * FROM never_enter_graph")
        (self.project / "linked.sql").symlink_to(self.project / "private.sql")
        (self.project / "job.sql").write_text("SELECT id FROM products WHERE id = 'private-literal'")
        run = self.scan_lineage("--exclude-stdin", exclude="excluded.sql\0")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertFalse(marker.exists())
        self.assertEqual(set(json.loads(run.stdout)["scope"]), {"job.sql", "sqlglot.py"})
        self.assertEqual(json.loads(run.stdout)["skipped"], 4)
        self.assertNotIn("private-literal", run.stdout + run.stderr)
        self.assertNotIn("never_enter_graph", run.stdout + run.stderr)
        (self.project / "job.sql").write_text("select 'broken-private-literal")
        run = self.scan_lineage("--exclude-stdin", exclude="excluded.sql\0")
        self.assertEqual(run.returncode, 4)
        self.assertNotIn("broken-private-literal", run.stdout + run.stderr)


if __name__ == "__main__":
    unittest.main()
