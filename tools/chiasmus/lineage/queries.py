"""Read saved SQL as syntax. Bind CTEs in their own scopes, never as tables."""
from dataclasses import dataclass, field
import re

from sqlglot import exp, parse_one, tokenize
from sqlglot.errors import SqlglotError
from sqlglot.lineage import lineage
from sqlglot.optimizer.eliminate_ctes import eliminate_ctes
from sqlglot.optimizer.normalize_identifiers import normalize_identifiers
from sqlglot.optimizer.scope import traverse_scope
from sqlglot.tokens import TokenType


@dataclass
class Flow:
    inputs: set = field(default_factory=set)
    fields: dict = field(default_factory=dict)
    partial: bool = False
    start: int = 0  # Earlier data-frame binding included in a Python writer's preview.
    qualifier: str = ""  # Only an explicit DataFrame alias can qualify field references.


@dataclass
class Output:
    name: str
    kind: str
    line: int
    end: int
    flow: Flow


def identifier(value):
    """Only literal names. Do not emit paths, arbitrary SQL or string values."""
    if isinstance(value, str) and re.fullmatch(r"[a-zA-Z_][\w$]*(?:\.[a-zA-Z_][\w$]*){0,3}", value):
        return value.lower()


def table_name(table, live):
    if not isinstance(table, exp.Table) or not all(isinstance(p, exp.Identifier) for p in table.parts):
        return None
    parts = [identifier(p.name) for p in table.parts]
    if not all(parts) or any("." in part for part in parts):
        return None
    if live and len(parts) == 2 and parts[0] == "live":
        parts.pop(0)
    return ".".join(parts)


def projection(query, live, named):
    """Keep value lineage separate from table reads for filters and joins."""
    for stream in list(query.find_all(exp.Stream)):
        # STREAM(LIVE.x) wraps a table in both Stream and Subquery.
        relation = stream.this
        if isinstance(relation, exp.Subquery) and isinstance(relation.this, exp.Table):
            relation = relation.this
        if not isinstance(relation, exp.Table):
            return Flow({None}, partial=True)
        if stream.alias:
            relation.set("alias", stream.args["alias"])
        stream.replace(relation)
    flow = Flow()
    if query.find(exp.CTE):
        normalize_identifiers(query, dialect="databricks")
        eliminate_ctes(query)
    for scope in traverse_scope(query):
        for _, source in scope.selected_sources.values():
            if isinstance(source, exp.Table):
                flow.inputs.add(table_name(source, live))
    if None in flow.inputs:
        flow.partial = True
    if not named or query.is_star or len(query.selects) > 256:
        flow.partial = True
        return flow
    names = [identifier(expr.output_name) for expr in query.selects]
    if None in names or len(set(names)) != len(names):
        # Refuse synthetic _col_N labels and collisions between equal aliases.
        flow.partial = True
        return flow
    try:
        # No schema guessing. SQLGlot emits Placeholder for ambiguous columns.
        projections = lineage(None, query, schema={}, dialect="databricks")
        for alias, root in projections.items():
            name = identifier(alias)
            if not name or "." in name:
                flow.partial = True
                continue
            sources = set()
            for leaf in root.walk():
                if leaf.downstream:
                    continue
                if isinstance(leaf.expression, exp.Table):
                    table = table_name(leaf.expression, live)
                    column = identifier(leaf.name.split(".")[-1])
                    if table and table in flow.inputs and column:
                        sources.add((table, column))
                    else:
                        flow.partial = True
                elif isinstance(leaf.expression, exp.Placeholder):
                    flow.partial = True
            flow.fields[name] = sources
    except (SqlglotError, ValueError, KeyError, RecursionError):
        flow.partial = True
    return flow


def statements(text):
    """Split on SQL tokens so quoted semicolons and comments cannot create jobs."""
    tokens = tokenize(text, read="databricks")
    start = 0
    for i in range(len(tokens) + 1):
        if i != len(tokens) and tokens[i].token_type != TokenType.SEMICOLON:
            continue
        part = tokens[start:i]
        start = i + 1
        if not part:
            continue
        first, last = part[0], part[-1]
        source = text[first.start:last.end + 1]
        # The current grammar supports REFRESH, but not legacy LIVE in DDL.
        match = re.match(r"(CREATE\s+(?:OR\s+REFRESH\s+)?(?:STREAMING\s+)?)LIVE(\s+(?:TABLE|VIEW)\b)",
                         source, re.I)
        if match:
            source = source[:match.end(1)] + "    " + source[match.start(2):]
        live = bool(match or re.match(r"CREATE\s+OR\s+REFRESH\b", source, re.I))
        yield source, first.line, last.line, live


def read_sql(text, offset=0, managed=False):
    """Return named outputs and anonymous SELECTs, retaining original line spans."""
    for source, begin, end, live in statements(text):
        try:
            stmt = parse_one(source, read="databricks")
            name = None
            named = True
            if isinstance(stmt, (exp.Create, exp.Insert)) and isinstance(stmt.expression, exp.Query):
                if isinstance(stmt, exp.Create) and stmt.kind not in ("VIEW", "TABLE"):
                    raise ValueError
                target = stmt.this
                if isinstance(target, exp.Schema):
                    named = False  # An explicit target list may rename fields by position.
                    target = target.this
                elif isinstance(stmt, exp.Insert):
                    named = stmt.args.get("by_name")
                name = table_name(target, live or managed)
                if not name:
                    raise ValueError
                query = stmt.expression
                # WITH before INSERT belongs to the statement. A second WITH
                # belongs to the inner query and can shadow the outer names.
                if outer := stmt.args.get("with_"):
                    if query.args.get("with_"):
                        query = exp.select("*").from_(query.subquery())
                    query.set("with_", outer)
            elif isinstance(stmt, exp.Query):
                query = stmt
            else:
                raise ValueError
            flow = projection(query, live or managed, named)
            yield Output(name, "DLT SQL" if live or managed else "SQL", begin + offset, end + offset, flow)
        except (SqlglotError, ValueError, KeyError, RecursionError):
            yield None
