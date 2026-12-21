# Trace a feature and test what could break

Start with the feature someone uses. For example, **can my agent still
read the selected code after I move into its terminal?**

Select the code, preview it with `SPC a v`, close the preview with `q`
and share with `SPC a s`. Press `SPC a r` to copy review instructions.
Paste them into the project agent. The [live query](ai-context.md) works
without a graph server. Stop sharing with `SPC a s`.

## A review you can repeat

1. Read `workbench_context` or run `workbench context` in a Workbench
   project terminal. Record the path, symbol, revision and unsaved flag.
   Compare the excerpt with the saved file before citing line numbers.
2. Find the trigger and the observable result. Follow calls in both
   directions. Look separately for keys, events, worker threads, process
   boundaries and configuration. Check nearby tests and the diff in Magit.
3. For each risk, give the affected workflow, evidence, and a test that
   would fail if the risk became real. Separate reproduced failures from
   possible ones. A reachable caller can continue to work unchanged.
4. Read the editor again. If the path, point, selection or revision has
   changed, recheck the affected claims. Moving a selection can change what
   the agent sees without changing the buffer revision.

### Worked example

The editor preview and the agent use the same snapshot. The preview
also works with sharing off. The agent must pass additional checks.

```mermaid
flowchart TD
    P["SPC a v · Preview"] --> I["Inspect editor"]
    S["SPC a s · Start sharing"] --> I
    C["workbench context"] --> R["Python read_context"]
    M["MCP workbench_context"] -. "worker thread" .-> R
    R -. "emacsclient socket" .-> Q["Check profile and project"]
    Q --> B["Build live snapshot"]
    I --> B
    B --> W["Choose source editor"]
    B --> X["Read editor at window point"]
    X --> G["Bound the text range"]
    G --> V["Use selection or visible text"]
```

The dashed links need evidence outside the ordinary call graph. In
[the Python bridge](../bin/workbench-context.py), `main` calls
`read_context` directly. The MCP handler passes the same function to
`anyio.to_thread.run_sync`. A fixed expression reaches
[`workbench-context-query`](../doom/modules/workflows/ai-context.el)
through the named daemon socket. The editor returns the same
[bounded excerpt](../doom/modules/tools/editor-context.el) to the
preview and the caller. When the agent pane has focus, the previous
ordinary editor supplies the text.

To check these links from a checkout, start with the existing tools.

```bash
git grep -n -e workbench-context--selection -e workbench-context--frame-deleted -- doom test
git grep -n -e read_context -e workbench-context-query -- bin doom
emacs -Q --batch -L test -l ert -l test-helper \
  -l test/unit/test-ai-context.el -f ert-run-tests-batch-and-exit
just test-behaviour personal
just test-behaviour personal files-frames
```

See [test prerequisites](testing-strategy.md#doom-behaviour-tests).
The graphical tests run on a temporary copy with private sockets.

### What actually failed

These were deliberate changes in separate test sessions on Emacs 31.1.
All three are absent from the working code.

| Isolated change | Observed consequence | Regression coverage |
| --- | --- | --- |
| Always use the focused pane | The editor query worked until focus moved to the project agent. The launcher then reported no eligible editor. | The subfolder ERT case and the launcher check with the agent focused. |
| Ignore the active selection | A second line outside the selection entered the excerpt. Both preview and launcher checks failed. | Four selection ERT cases and three graphical checks. |
| Remove the frame deletion hook | Closing the owner left a stale grant. The other client was still denied, but the grant should have been cleared. | A registration test and the two-client closing check. |

The original unit tests directly invoked the frame handler. All 26 still
passed when the hook was removed. The [new unit test](../test/unit/test-ai-context.el)
checks both registrations. The [graphical suite](../test/run-behaviour-tests.sh)
closes the real owner and expects `disabled`. This protects the difference
between temporary refusal and permanent revocation.

## What the graph tools found

This comparison used disposable copies of Workbench in December 2026.
It measures one feature, so results may differ for other languages.

| Tool | Observations |
| --- | --- |
| [Chiasmus 0.1.41](https://www.npmjs.com/package/chiasmus/v/0.1.41) | Found Python `main → read_context`. Missed the worker callback and the socket hop. Built-in analysis counted zero files for three Emacs Lisp modules. Common Lisp support does not cover `.el`. |
| Chiasmus with an experimental [custom adapter](https://github.com/yogthos/chiasmus#custom-language-adapters) | Mapped all three modules with [tree-sitter-elisp](https://github.com/Wilfred/tree-sitter-elisp). Found the five calls from preview to selection. The adapter labels literal hook registrations separately. It is outside the Workbench installation. |
| [CodeGraphContext 0.6.15](https://github.com/CodeGraphContext/CodeGraphContext) | The Relate backend found the same five calls with built-in Lisp support. Its frame handler caller list showed tests and missed the runtime event. |
| [Codebase Memory 0.13.0](https://github.com/DeusData/codebase-memory-mcp) | Its inbound trace found both snapshot callers. The frame handler had zero reported callers. |
| [Infigraph 3.2.18](https://github.com/intuit/infigraph) | In a separate Lisp-only scan with embeddings disabled, the three modules yielded 37 symbols and zero call edges. |

[GitNexus](https://github.com/abhigyanpatwari/GitNexus) also offers process
and impact queries. Its published license is PolyForm Noncommercial and
ordinary analysis can write agent configuration. Check suitability before
any work use. Its documented `--index-only` option skips repository setup.

## Using Chiasmus with an agent

Pilot [Chiasmus](https://github.com/yogthos/chiasmus) in a trusted project
that uses a supported language, such as Python. Prefer a pinned local
installation running over stdio. For this task, give the agent access to
`chiasmus_map` and `chiasmus_graph`. Keep the editor query separate.

> Read my editor first. Call chiasmus_map on the relevant saved files.
> Check that the intended file and symbol were actually parsed. Use
> chiasmus_graph with callers, path and impact. Find the keys, hooks,
> thread handoffs and configuration outside those paths. Show me the
> flow, the top risks and the tests that would expose each one. Cite
> locations and flag discrepancies with unsaved text. Leave files unchanged.

For a small probe, ask `chiasmus_map` for `bin/workbench-context.py` with
`mode="file"`. Then use these arguments with `chiasmus_graph`.

```json
{
  "files": ["bin/workbench-context.py"],
  "analysis": "path",
  "from": "main",
  "to": "read_context"
}
```

In the local Codex tool test, a new unsaved line moved the selected
function from line 33 to 34. Chiasmus still reported 33. The live
query reported 34. For that review, cite line 34 in the live buffer and
line 33 in the saved revision.

**Access is independent.** Stopping editor sharing blocks future
`workbench_context` calls. It does not stop an independent server reading
files on disk. Check project policy, tool permissions, cache locations and
which model receives results. Use explicit files for the first trial.
Workbench does not install Chiasmus or modify any agent settings.

### Follow a change into deployment

In a small Go fixture, the call graph linked `reports.Preview` through
`reports.buildReport` to `reports.rowLimit` in another file. Impact analysis
also identified `reports.TestPreview`. Ask for the package-qualified name
from the map if the symbol under the cursor is ambiguous.

The limit came from `REPORT_LIMIT`. The tree-sitter map included the Go files
and skipped the Terraform, YAML and shell files. Search for the setting
across the checkout, for example with `git grep -n -F REPORT_LIMIT`.
Follow both the code that consumes it and the configuration that sets it.

In an initialized, trusted Terraform directory, use
[`terraform graph`](https://developer.hashicorp.com/terraform/cli/commands/graph)
for resource dependencies. In a local fixture this showed the deployment
depending on the report resource. The default graph shows resource ordering.
It cannot predict replacement or downtime. Consult the reviewed plan before
making that claim. [`terraform validate`](https://developer.hashicorp.com/terraform/cli/commands/validate)
checks configuration consistency without verifying remote services.
