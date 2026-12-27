// Pure list logic for the Herdr panel. No QML types, no globals: every
// function takes what it needs, so tests/harness can drive it directly.
// docs/agent-list.md is the spec these functions implement.

// Lowercase in the shell's locale and drop combining marks, so a title with an
// accent can be found without typing it.
function fold(text, locale) {
  var folded = String(text === undefined || text === null ? "" : text).toLocaleLowerCase(locale)
  if (folded.normalize) folded = folded.normalize("NFD").replace(/[\u0300-\u036f]/g, "")
  return folded
}

function tokens(query, locale) {
  return fold(query, locale).split(/\s+/).filter(function(token) { return token.length > 0 })
}

// Every token must appear somewhere in the record. Titles are only part of the
// haystack: in a real herd almost half the pane titles are the shell prompt, so
// paths, programs, and containers carry the search.
function haystack(agent, locale) {
  return fold([agent.name, agent.agent, agent.repo, agent.cwd, agent.session,
               agent.host, agent.workspace, agent.tab].join(" "), locale)
}

function matches(agent, queryTokens, locale) {
  if (queryTokens.length === 0) return true
  var hay = haystack(agent, locale)
  for (var i = 0; i < queryTokens.length; i++)
    if (hay.indexOf(queryTokens[i]) < 0) return false
  return true
}

function placeLabel(agent, emptyLabel) {
  var parts = []
  if (agent.host) parts.push(String(agent.host))
  if (agent.session) parts.push(String(agent.session))
  return parts.length > 0 ? parts.join("/") : emptyLabel
}

// The label a row shows. Stable fields only: the pane title, then the directory
// the pane started in, then the pane id. The directory the agent works in now
// (`cwd`) is display-only, so a row never renames itself when the agent cds.
function agentLabel(agent, remoteEnabled, sessionsEnabled, fallback) {
  agent = agent || {}
  var parts = []
  if (remoteEnabled) parts.push(String(agent.host || "") || "local")
  if (sessionsEnabled) parts.push(String(agent.session || "default"))
  var name = String(agent.name || fallback)
  return parts.length > 0 ? parts.join("/") + ": " + name : name
}

// Rows carry only identity and section; status, title, and directory are read
// through the returned lookup, so a poll that changes only those values need not
// touch the model. `sectionFor` supplies the section label, which keeps
// translation in QML rather than in here.
function buildRows(agents, query, locale, sectionFor) {
  var queryTokens = tokens(query, locale)
  var rows = []
  var lookup = {}
  var counts = {}
  var list = agents || []
  for (var i = 0; i < list.length; i++) {
    var agent = list[i] || {}
    if (!matches(agent, queryTokens, locale)) continue
    var key = String(agent.key || "")
    var section = String(sectionFor(agent))
    rows.push({ key: key, section: section })
    lookup[key] = agent
    counts[section] = (counts[section] || 0) + 1
  }
  var signature = rows.map(function(row) {
    return row.section + "\u0001" + row.key
  }).join("\u0002")
  return { rows: rows, lookup: lookup, counts: counts, signature: signature }
}
