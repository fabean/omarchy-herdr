### Repository URL

https://github.com/fabean/omarchy-herdr

### Category

Developer Tools

### Tags

ai, bar, quickshell

### Suggest a missing tag

_No response_

### Maintainer notes

Requires herdr-core (`hc`) or the legacy Herdr CLI and server, jq, GNU coreutils (`timeout`), and an Omarchy-compatible Nerd Font. Core agents open in herdr-app (previously herdr-gui). The widget polls core every three seconds, including its registered remote machines, and falls back to the legacy CLI and configured SSH targets when core is unavailable. The legacy fallback polls every running local Herdr session, so `herdr --session work` agents appear beside `default` ones. Legacy SSH polling is noninteractive with short connection timeouts. The panel has Compact (default) and Comfortable layouts, switchable inline and persisted in the widget's own shell.json entry.

### Submission checklist

- [x] The repository is public and contains installation and removal instructions.
- [x] I have documented the plugin license and any external dependencies.
- [x] I confirm that I own or have permission to submit this plugin and its preview assets.
- [x] The plugin does not overwrite user configuration without explicit consent.
- [x] I understand that approval is for listing and is not a security review.
