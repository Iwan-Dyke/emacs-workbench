"""Small, non-executing Python reader for DLT, Lakeflow and ordinary data frames."""
import ast
from dataclasses import replace

from sqlglot.errors import SqlglotError

from queries import Flow, Output, identifier, read_sql


def path(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        return path(node.value) + "." + node.attr
    return ""


def argument(call, keyword, position=0):
    return next((kw.value for kw in call.keywords if kw.arg == keyword),
                call.args[position] if len(call.args) > position else None)


def string(node):
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None


def field_sources(frame, name):
    if name in frame.fields:
        return frame.fields[name]
    if not frame.fields and len(frame.inputs) == 1 and not frame.partial:
        table = next(iter(frame.inputs))
        if table and name:
            return {(table, name)}


def selected_field(frame, node):
    if isinstance(node, ast.Call) and path(node.func) in ("col", "F.col", "functions.col"):
        node = argument(node, "col")
    name = identifier(string(node))
    return name.removeprefix(frame.qualifier) if name else None


def expression_sources(frame, expr):
    if isinstance(expr, ast.BinOp):
        a, b = expression_sources(frame, expr.left), expression_sources(frame, expr.right)
        if a is not None and b is not None:
            return a | b
    if isinstance(expr, ast.Constant) and isinstance(expr.value, (int, float)):
        return set()
    if isinstance(expr, ast.Call):
        return field_sources(frame, selected_field(frame, expr))


def select_frame_fields(frame, args):
    fields, partial = {}, frame.partial
    for column in args:
        name = selected_field(frame, column)
        if name:
            refs = field_sources(frame, name)
        elif isinstance(column, ast.Call) and isinstance(column.func, ast.Attribute) and column.func.attr == "alias":
            name = identifier(string(argument(column, "alias")))
            refs = expression_sources(frame, column.func.value)
        else:
            refs = None
        if name in fields:
            return Flow(frame.inputs, partial=True, start=frame.start)
        if name and refs is not None:
            fields[name] = refs
        else:
            partial = True
    return Flow(frame.inputs, fields, partial, frame.start)


def sql(call, managed):
    text = string(argument(call, "sqlQuery" if path(call.func) == "spark.sql" else "sql"))
    if text:
        try:
            queries = list(read_sql(text, managed=managed))
            if len(queries) == 1:
                return queries[0]
        except (SqlglotError, RecursionError):
            pass


def expression(node, env, managed):
    """Follow the expression actually returned or written. No search through dead reads."""
    if isinstance(node, ast.Name):
        return env.get(node.id)
    if not isinstance(node, ast.Call):
        return None
    fn = path(node.func)
    if fn in ("spark.table", "spark.read.table", "spark.readStream.table", "dlt.read", "dlt.read_stream"):
        name = identifier(string(argument(node, "tableName" if fn.startswith("spark.") else "name")))
        if name and managed and name.startswith("live."):
            name = name[5:]
        return Flow({name}, partial=not name, start=node.lineno)
    if fn in ("spark.sql", "pd.read_sql", "pd.read_sql_query", "pandas.read_sql", "pandas.read_sql_query"):
        query = sql(node, managed)
        if query and not query.name:
            return replace(query.flow, start=node.lineno)
        return Flow({None}, partial=True, start=node.lineno)
    if not isinstance(node.func, ast.Attribute):
        return None
    method = node.func.attr
    frame = expression(node.func.value, env, managed)
    if not frame:
        return None
    if method == "alias":
        alias = identifier(string(argument(node, "alias")))
        if alias and "." not in alias:
            return replace(frame, qualifier=alias + ".")
        return Flow(frame.inputs, partial=True, start=frame.start)
    if method in ("where", "filter", "distinct", "dropDuplicates", "limit",
                  "orderBy", "sort", "cache", "repartition", "coalesce"):
        return frame
    if method == "select":
        return select_frame_fields(frame, node.args)
    if method in ("join", "union", "unionByName", "merge"):
        other = expression(argument(node, "other"), env, managed)
        return Flow(frame.inputs | (other.inputs if other else {None}), partial=True,
                    start=min(frame.start, other.start) if other else frame.start)
    if method in ("withColumn", "withColumnRenamed", "selectExpr", "groupBy", "agg", "drop"):
        return Flow(frame.inputs, partial=True, start=frame.start)
    return None


def writer(call):
    if not isinstance(call, ast.Call) or not isinstance(call.func, ast.Attribute):
        return None
    method = call.func.attr
    obj = call.func.value
    if method in ("saveAsTable", "insertInto", "toTable"):
        while isinstance(obj, ast.Call) and isinstance(obj.func, ast.Attribute) and obj.func.attr in (
                "mode", "format", "option", "options", "partitionBy", "outputMode", "trigger"):
            obj = obj.func.value
        if isinstance(obj, ast.Attribute) and obj.attr in ("write", "writeStream"):
            return obj.value, identifier(string(argument(call, "tableName")))
    if method in ("createOrReplaceTempView", "createTempView", "to_sql"):
        name = identifier(string(argument(call, "name")))
        if method == "to_sql" and (schema := argument(call, "schema", 2)) is not None:
            prefix = identifier(string(schema))
            name = f"{prefix}.{name}" if prefix and name else None
        return obj, name


def bind_frame(stmt, env, managed):
    """Both kinds of job replace a binding, even when the new value is unknown."""
    if stmt.value is None:  # A bare annotation leaves the existing value intact.
        return
    frame = expression(stmt.value, env, managed)
    targets = stmt.targets if isinstance(stmt, ast.Assign) else [stmt.target]
    for target in targets:
        if isinstance(target, ast.Name):
            env[target.id] = frame
        else:
            # Destructuring cannot safely assign the same frame to each target.
            invalidate_bindings(target, env)


def invalidate_bindings(stmt, env):
    for obj in ast.walk(stmt):
        if isinstance(obj, ast.Name) and isinstance(obj.ctx, (ast.Store, ast.Del)):
            env[obj.id] = None


def managed_output(fn, env, prefixes, parameters):
    for decorator in fn.decorator_list:
        tag = decorator.func if isinstance(decorator, ast.Call) else decorator
        owner, _, kind = path(tag).rpartition(".")
        if owner not in prefixes or kind not in ("table", "view", "materialized_view", "temporary_view"):
            continue
        option = argument(decorator, "name") if isinstance(decorator, ast.Call) else None
        name = identifier(fn.name if option is None else string(option))
        if not name:
            yield None
            return
        local = env.copy()
        for name_arg in parameters:
            local.pop(name_arg, None)
        frame = None
        for stmt in fn.body:
            if isinstance(stmt, ast.Return):
                frame = expression(stmt.value, local, True)
                break
            if isinstance(stmt, (ast.Assign, ast.AnnAssign)):
                bind_frame(stmt, local, True)
            elif not isinstance(stmt, ast.Expr):
                break
        yield Output(name, "DLT Python", fn.decorator_list[0].lineno, fn.end_lineno,
                     frame or Flow({None}, partial=True))
        return


def python_output(stmt, env):
    call = stmt.value
    if sink := writer(call):
        frame = expression(sink[0], env, False)
        if not sink[1] or not frame:
            yield None
            return
        if call.func.attr == "insertInto":
            # Spark matches by position. Other writes can still use the names.
            frame = replace(frame, fields={}, partial=True)
        yield Output(sink[1], "Python", frame.start or stmt.lineno, stmt.end_lineno, frame)
    elif isinstance(call, ast.Call) and path(call.func) == "spark.sql":
        query = sql(call, False)
        if not query:
            yield None
        elif query.name:
            yield replace(query, line=stmt.lineno, end=stmt.end_lineno)


class PythonScope:
    """Syntactic bindings for one file in saved cell order, never a live notebook."""

    def __init__(self, prefixes=None):
        self.env = {}
        self.prefixes = {"dlt", "dp", "sdp"} if prefixes is None else prefixes

    def read_cell(self, text, offset):
        tree = ast.parse(text)
        ast.increment_lineno(tree, offset)
        yield from self.read_statements(tree.body)

    def bind_imports(self, stmt):
        module = getattr(stmt, "module", None)
        for item in stmt.names:
            name = item.asname or item.name.split(".")[0]
            if (module, item.name) in ((None, "dlt"), ("pyspark", "pipelines")):
                self.prefixes.add(name)
                self.env.pop(name, None)
            else:
                self.env[name] = None

    def read_statements(self, body):
        for stmt in body:
            if isinstance(stmt, (ast.Import, ast.ImportFrom)):
                self.bind_imports(stmt)
            elif isinstance(stmt, ast.FunctionDef):
                prefixes = self.prefixes.difference(self.env)
                parameters = {a.arg for a in ast.iter_child_nodes(stmt.args) if isinstance(a, ast.arg)}
                managed = list(managed_output(stmt, self.env, prefixes, parameters))
                if managed:
                    yield from managed
                else:
                    yield from PythonScope(prefixes - parameters).read_statements(stmt.body)
                self.env[stmt.name] = None
            elif isinstance(stmt, ast.Return):
                break
            elif isinstance(stmt, (ast.Assign, ast.AnnAssign, ast.Expr)):
                yield from python_output(stmt, self.env)
                if not isinstance(stmt, ast.Expr):
                    bind_frame(stmt, self.env, False)
            else:
                # Don't carry a stale frame through a possible reassignment.
                invalidate_bindings(stmt, self.env)
