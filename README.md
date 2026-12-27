# Herdr for Omarchy

An Omarchy bar widget for monitoring [Herdr](https://herdr.dev) agents. It shows active or blocked agent counts in the bar and opens a detailed, keyboard-accessible panel with the status of every agent.

![Herdr agent activity panel in the Omarchy bar](preview.png)

## Requirements

- Omarchy with the Quattro shell plugin system
- [Herdr](https://herdr.dev)'s `herdr-core` (or `hc`) available on `PATH`, with its server running; the legacy `herdr` CLI is also supported
- `herdr-app` (previously `herdr-gui`) for focusing core agents in the desktop GUI
- `jq`
- GNU coreutils (`timeout`)
- OpenSSH when remote hosts are configured
- An Omarchy-compatible Nerd Font for the status icons

The plugin polls `herdr-core ls --json` every three seconds, including agents on machines registered with core. The widget draws once per monitor but polls once per shell: the first copy runs the poll and the others render its result. Terminals without an agent status (such as ordinary shells) and finished terminals are excluded. Blocked agents and errors receive the urgent indicator.

If core is unavailable, the plugin falls back to `herdr agent list` and the SSH targets listed in `remote-hosts`. SSH polling uses batch mode and short timeouts, so an offline host or one that needs a password cannot stall the bar. A successful core response, including an empty agent list, takes precedence over the legacy server. Polling does not start a stopped core server.

Agents are labelled with their pane title, the same title Herdr shows, so several agents working in one repository stay distinguishable. A pane still showing its shell prompt falls back to the directory name, then to the pane id. The panel's second line names the program (`agy`, `mistral-vibe`, …) and a home-relative working directory; Comfortable layout also includes the pane address.

When more than one Herdr session is running, names carry their session (`work: fix checkout`), and a host seen over `remote-hosts` or herdr-core adds its own (`vps/work: api`). A single local session keeps bare names.

## Install

Review the source before installing. Omarchy plugins run as unsandboxed code inside the long-running shell process.

```bash
omarchy plugin add https://github.com/fabean/omarchy-herdr.git --enable
```

The widget is placed in the right bar section by default. If it was installed without `--enable`, enable it later:

```bash
omarchy plugin enable io.github.fabean.herdr --section right
```

## Use

- Hover the widget for a one-line summary of what the agents are doing, naming the agent that wants attention.
- Left-click the widget to open or close the agent panel.
- Click an agent to show it in Herdr, including remote agents and sub-agents. The plugin raises the desktop GUI and opens it when needed. Legacy agents still focus or open the terminal-based Herdr client.
- Right-click the widget to refresh immediately.
- In the panel, type to filter the list, use the arrow keys to move, and press `Enter` to focus the selected agent. `Ctrl+G` cycles the grouping (attention, repository, workspace, program, session), `Ctrl+R` refreshes, and `Escape` clears the filter before it closes the panel.
- **Compact** is the default layout: a small title badge, a separate nonzero status line, and more room for agents. **Comfortable** restores the large hero, overview cards, and pane addresses. Click the layout icon or press `Ctrl+L` to switch; the choice is saved in the widget's inline `shell.json` entry as `"layout": "compact"` or `"layout": "comfortable"`.
- The group button shows its shortcut on hover, the search line has a clear button while filtering, and a filtered header shows both matching and total counts.
- When Herdr is unavailable, the widget displays an offline indicator.

## Remote hosts

With herdr-core, use `hc machine add <target>` to register remote machines. The widget discovers these automatically and focuses their agents in the local GUI. No `remote-hosts` file is needed for core; that file is used only by the legacy fallback.

For the legacy Herdr server, add one SSH target per line to `remote-hosts` in the installed plugin directory. Targets may be hostnames, `user@host` values, or aliases from `~/.ssh/config`.

```text
# ~/.config/omarchy/plugins/io.github.fabean.herdr/remote-hosts
Hitmonlee
user@192.0.2.10
```

Set up key-based SSH authentication first. The widget never opens an SSH password prompt.

## Sessions

Herdr keeps each named session (`herdr --session work`) behind its own server. The widget polls every running local session, so `work` agents appear beside `default` ones and are prefixed with their session. A stopped session is never started by polling; attach to it first.

Remote hosts are polled once, for the session each runs by default. Listing their sessions too would double the SSH round trips on every poll.

When at least one core machine or legacy remote host is configured, agent names are prefixed with their source, such as `local: api` or `Hitmonlee: worker`. Without remote hosts, local agent names are shown without a prefix.

## Update

```bash
omarchy plugin update io.github.fabean.herdr
```

## Remove

```bash
omarchy plugin remove io.github.fabean.herdr
```

Removal deletes only the plugin checkout and removes the widget from the Omarchy bar configuration. It does not remove Herdr or its data.

## Translations

The panel's strings live in `i18n/en.json`, one flat JSON catalog per Omarchy language code (`en.json`, `da.json`, `pt-BR.json`). The widget follows the language picked under Setup > Region > Language without a restart, falls back to English for a string a catalog is missing, and formats numbers in that language. Copy `en.json` to `<code>.json` and translate the values to add a language; leave `%1` placeholders in place.

## The agent list

`docs/agent-list.md` is the spec the list implements: the record, its identity key, the canonical order, the filter and grouping functions, and the selection and rebuild rules. Read it before changing the panel.

## Develop

Run the compatibility tests (Python 3, Bash, and `jq`):

```bash
python -m unittest discover -s tests -v
```

Run the list logic tests (node, no display needed):

```bash
node tests/logic/test-list-logic.mjs
```

Validate the plugin against the installed Omarchy manifest schema:

```bash
omarchy plugin validate .
```

For local testing, install from a local Git remote or copy the repository into `~/.config/omarchy/plugins/io.github.fabean.herdr` and rescan plugins.

## License

[MIT](LICENSE)
