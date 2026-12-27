# 0086. Discover commands from active keymaps

Date 2026-12-27 · Proposed · Extends [0007](0007-centralize-custom-keybindings.md) and [0010](0010-use-space-as-only-leader-key.md)

## Context

Users recognise a task or remember part of a shortcut. A complete Emacs
command list assumes knowledge of command names. The same key can open
ticket evidence on PACE, start typing in a file or send text to an agent.

## Decision

Use short which-key menus over the existing maps. Extend standard Doom
groups in place. Expose the same action finder from Space and Ctrl-X.
Match ordinary words, synonyms and shortcut spellings through the current
Vertico and Orderless stack. Keep queries out of history. Check both the
raw and remapped command against the active binding. Execute the verified
key in its original pane, including its final event for key-aware commands.

## Consequences

The finder deliberately covers a subset. Full menus and `M-x` stay
available. Keep labels and search terms next to the finder and check
their live bindings in graphical Doom. A missing binding hides an action.
Only the original command owns side effects and consent.
