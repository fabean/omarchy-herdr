# The agent list: information model and interaction

This is the spec for the panel's agent list. It exists so the list can be
implemented, reviewed, and tested by someone who has not read the QML.

## 1. The question the list answers

Past a handful of agents the list stops being a list and becomes a herd, and a
herd needs triage rather than reading. The panel therefore answers two
questions, in this order:

1. **Who needs me?** Which agents are blocked, erroring, or working.
2. **Where is the one I am thinking of?** Find a specific agent by name,
   program, repository, session, or host.

Everything below serves those two questions in that order. Anything that does
not — a status legend, a second sorting mode, a settings page — is out of scope.

## 2. What a real herd looks like

One live capture from a working machine, `herdr 0.9.5`, 16 agents:

| axis | distribution |
| --- | --- |
| status | idle 10, working 5, unknown 1 |
| program | 8 / 6 / 2 across three programs |
| repository | 8 / 4 / 2 / 2 across four repositories |
| workspace | 7 / 4 / 2 / 2, closely mirroring repository |
| pane title | 7 shell prompt, 5 agent-set title, 4 other |
| focused | 1 |

`blocked`, `error`, and `done` did not occur during the capture; they are
covered by recorded fixtures instead. This is one snapshot, not a longitudinal
study — a limitation, stated rather than hidden.

Consequences:

- Two thirds of the herd is idle, so **attention leads** and the resting herd
  never pushes a blocked agent off screen.
- Repository and workspace are the meaningful containers; program is a coarse
  filter, not a container.
- Almost half the pane titles are the shell prompt rather than a label, so
  **search must match paths and programs, not only titles**.
- Exactly one agent is focused, and that is worth saying out loud on its row.

## 3. The record

One row of `state.sh` output. Fields the list reads:

| field | source | stability |
| --- | --- | --- |
| `key` | `host/session/pane`, or the core address | stable for the life of the pane |
| `name` | pane title, then the directory the pane started in, then the pane id | stable unless renamed |
| `status` | Herdr lifecycle state | changes constantly |
| `agent` | program | stable |
| `repo` | directory the pane started in | stable |
| `cwd` | directory the agent works in now | changes as the agent moves |
| `workspace`, `tab`, `host`, `session` | containers | stable |
| `focused` | Herdr | changes |
| `paneId`, `terminalId`, `backend` | addressing | stable |

Rules that follow:

- **Labels and groups come only from stable fields.** `name` and `repo` come
  from the directory the pane *started* in; `cwd` follows the agent into
  subdirectories and is display-only. A row must not rename itself or jump
  groups because its agent ran `cd`.
- **Status vocabulary** is Herdr's: `working`, `idle`, `blocked`, `done`,
  `unknown`. Anything else is displayed as a word and ranked last.

## 4. Identity, rank, order

- **Identity** is `key`, never the row index. It survives status changes,
  renames, directory changes, and polls.
- **Rank**: `blocked`/`error` = 0, `working` = 1, `done` = 2, `idle` = 3,
  anything else = 4.
- **Canonical order**: rank, then host, session, repo, name, key. Deterministic
  for equal ranks, so two polls of an unchanged herd produce the same list.

## 5. Views are functions of the record

**Filter.** The query is split on whitespace; every token must appear in the
folded haystack, which is built from `name`, `agent`, `repo`, `cwd`, `session`,
`host`, `workspace`, and `tab`. Folding lowercases in the shell's locale and
strips combining marks, so `Atla` finds `atlas` and an accented title can be
found without typing the accent. Filtering never runs a process; it is pure
QML over at most a few hundred records.

**Group.** One of:

| group | header | order of groups |
| --- | --- | --- |
| attention (default) | Needs you / Working / Done / Idle / Other | canonical rank |
| repo | repository name | first appearance in canonical order |
| workspace | workspace id, or the session and host when there is no workspace | first appearance |
| program | program name | first appearance |
| session | `host/session` | first appearance |

Inside a group, rows keep canonical order. The model stable-partitions rows by
section because `ListView` merges only adjacent equal sections; a repository or
workspace therefore appears once, never in several separated runs. An empty
group is never shown; a filter that matches nothing shows an empty state naming
the query.

**Layout changes density, not the model.** Both layouts use the same records,
filter, grouping, selection, and rebuild rules:

- **Compact** (the default) uses a smaller hero, replaces the overview cards
  with a one-line nonzero status summary on its own row, gives the saved space
  to the list, and omits the low-level pane address from row metadata. The
  active badge stays with the title rather than crowding the summary below.
- **Comfortable** keeps the larger hero, overview cards, and pane address.
- List height includes rows, section delegates, and their spacing, capped at
  460 in Compact and 340 in Comfortable; section headers never consume rows
  invisibly.
- The inline layout button or `Ctrl+L` toggles the choice. The validated
  `layout` value in the widget's inline `shell.json` entry is `compact` or
  `comfortable`; missing and unknown values fall back to `compact`.
- Row status text is hidden only when the Attention section already says the
  same word. Blocked versus Error and unclassified statuses remain explicit.

## 6. Selection, scroll, and rebuilds

- **Selection is a key, not an index.** After any rebuild the selected key is
  kept if it still exists; otherwise the row now at the old index is selected,
  clamped to the list; otherwise nothing is selected. Opening the panel clears
  the selection rather than presenting the first row as chosen; Enter with no
  selection still activates the first row.
- **Reveal only on intent**: explicit movement, a filter or group change, or
  opening the panel. A background poll never moves the scroll position.
- **Rebuild only on structure change.** Rows carry `key` and `section`; status,
  title, and directory are read through a keyed lookup. A poll that changes
  only those values creates no delegates, and one that only reorders them
  rebuilds.
- Rows render `Text.PlainText`; Herdr titles are untrusted input.

## 7. Keys

| key | action |
| --- | --- |
| printable characters | extend the filter (the search line keeps focus) |
| Backspace, Ctrl+Backspace, Ctrl+U | delete a character, a word, the filter |
| Up, Down | move the selection, revealing it |
| Enter, Space | focus the selected agent; with nothing selected, the first row |
| Escape | clear the filter; when it is already empty, close the panel |
| Ctrl+G | cycle the grouping |
| Ctrl+L | toggle Compact/Comfortable and persist the choice |
| Ctrl+R | refresh now |
| Tab | move to the next panel |

Clicking a row focuses that agent; clicking the group button cycles grouping;
clicking the layout button toggles density. The search line has a clear button
while a filter is active, and its result header reads `shown of total` when
filtered. The bar widget keeps its single number and its tooltip.

## 8. Non-goals

No separate settings page, no additional layout modes without a distinct user
need, no new timers, no process per keystroke, no notification behaviour, no
changes to the bar label.

## 9. What proves it

- Recorded payload fixtures (`tests/fixtures/`) driving the Python suite, so field
  mapping and ordering are checked against captured shapes.
- `tests/logic/test-list-logic.mjs` runs the pure list logic under node: folding,
  token matching across every field, contiguous grouping labels and counts, empty
  results, label stability, layout validation, section-aware list height, metadata,
  and the rebuild signature. It asserts that a status-only change keeps the signature
  (no rebuild) while an identity or filter change rebuilds, and times a 200-record
  filter.
- `qmllint`, `omarchy plugin validate`, and the Python suite, including translation
  catalog coverage.
- Quickshell-hosted fixture renders cover Compact and Comfortable, an active filter
  with its clear button and `shown of total` header, repository grouping with
  contiguous sections, the focused row, and no initial selection. A mock settings
  host observes both layout values without writing the user's `shell.json`.
- `AgentList.delegateCreations` and `AgentList.rebuilds` exist as diagnostics for
  measuring delegate churn in a running shell.
- A day of keyboard-only use on a real herd.
