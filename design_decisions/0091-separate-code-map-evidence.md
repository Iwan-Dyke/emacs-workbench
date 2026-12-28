# 0091. Separate the evidence for code map links

Date 2026-12-28 · Proposed · Extends [0071](0071-trace-saved-project-code.md)

## Context

A direct source reference can be in a branch that never runs. A renderer
selected through a variable can run despite having no direct link on the
map. Engineers need to distinguish these cases when tracing a change.
Exploring unfamiliar projects must stay safe without executing them.

## Decision

Keep direct references in the existing reader. The explorer reports
explicit callback choices separately and includes a hash for each saved
file. Leave ordinary Trace and MCP paths unchanged. Only a separate,
explicit action can supply runtime evidence. Offer scoped, temporary
Emacs instrumentation or an explicit local report. The standalone Python
collector runs only at the user's request. Accept a report only when all
its endpoints resolve uniquely against the current scope and saved files.

Use the existing directed definition pair as the unit of evidence.
Retain the source evidence and count each pair once, preferring Observed,
then Static, then Possible. Group by direction and kind for inspection.
Project filters from the same snapshot for the map and impact walk.
Both renderers use the same counts, order and example selection. Vary
line patterns and text so colour is optional.

## Consequences

Opening a map stays read-only. A run adds no persistent project index or
background watcher. Returning to a hidden map keeps observations, while
a fresh scan or workspace close retires them. Recording adds overhead
during the requested action. Coverage is partial. A trusted recorder can
establish a pair in one run, without establishing every possible path,
call order or test coverage. Hashes validate source consistency and say
nothing about who produced a report. See the [guide](../docs/code-maps.md#read-the-three-link-types).
