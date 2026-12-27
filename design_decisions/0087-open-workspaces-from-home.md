# 0087. Open workspaces from Home

Date 2026-12-27 · Proposed · Extends [0013](0013-start-clean-and-defer-session-restore.md) and [0023](0023-use-tmux-like-workbench-launcher-lifecycle.md)

## Context

Starting either profile prepared six tools beyond the first tab. Opening
a frame could start an assistant, collect Jira and scan repositories before
the user had chosen a task. Removing startup calls alone would leave users
without a list of the available tools. A separate session store would
duplicate Doom's records of open perspectives and layouts.

## Decision

Keep the protected first perspective named Home in both profiles.
Extend the existing reserved-name catalogue with a
[registration contract](../docs/home.md#register-a-workspace). Keep the ID
stable across renames. Use Doom to determine whether a perspective exists
and which frames have it selected. Keep only lifecycle markers not available
from Doom, including failed attempts and explicit closure.

Session switches to the destination before its first launch and rolls
back only a newly created perspective on error. A subsequent visit uses
the saved layout. The frame-local navigation helper owns the return route.
Doom's existing pre-kill hook lets pending-write guards run before owners
release services. Closing a client is independent of closing a session.

Home displays the same profile-filtered data in Canvas and native text.
Rendering and input have no application-specific launch branches. Status
providers may read memory only. Explicit startup lists remain ordered and
grant no additional permissions. Jira collection requires a live client.
KNOT and assistant context keep their existing profile gates.

## Consequences

Costs move to the first use of a tool. A session in the background may
continue collecting data until closed. Closing the last owner cancels its
automatic work, subject to protections such as finishing an active pull.
No local session database or new dependency is needed. Recent project
paths are ephemeral. A user who needs an enduring return point can pin a
checkout and save a personal next step.

[Behaviour tests](../docs/testing-strategy.md#doom-behaviour-tests) cover
the cold path, opt-in startup order, two clients, a new registry entry,
click and keyboard dispatch, retained edits, partial launch failure, cleanup
and reopening. The separate KNOT journeys exercise real draft recovery and
watcher teardown on synthetic notes.
