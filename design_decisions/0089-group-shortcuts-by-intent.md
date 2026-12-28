# 0089. Group shortcuts by intent

Date 2026-12-28 · Proposed · Extends [0086](0086-discover-commands-from-active-keymaps.md) and [0087](0087-open-workspaces-from-home.md)

## Context

Home and the leader menu assigned different destinations to the same
letters. For example, `r` opened Repos from Home while `SPC w r` resized a
pane. Several tool commands rebuilt a view even when a session was already
open. Remembering a letter did little to predict the result.

## Decision

Use the registered Home letter after `SPC w`. Bind by stable ID at
registration time and delegate to the existing activation path. Keep
explicit view commands distinct from resuming a session. Include tools
without a letter and open project tabs in the workspace picker.

Group panes under `SPC p`, projects under `SPC P` and Emacs settings under
`SPC e`. Reuse Doom's project map and extend existing groups where possible.
Keep existing assistant and terminal keys. Define local keys in the views
that own them. Keep short menus and search vocabulary separate from dispatch.

## Consequences

Seven old workspace letters change meaning. The [migration table](../docs/keybindings.md#if-you-remember-the-previous-keys)
gives their current paths. A custom binding takes priority over a generated
letter. A registered letter can replace a compatibility alias. The picker
remains available either way.

The finder checks remaps and the originating pane after completing a
prompt. Selecting a search result to enable sharing requires confirmation.
The existing context command still owns authorisation and stopping.
Check live menus and command execution in both profiles when changing keys.
