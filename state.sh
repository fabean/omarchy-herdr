#!/usr/bin/env bash

set -u

plugin_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
hosts_file="$plugin_dir/remote-hosts"
work_dir="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$work_dir"' EXIT

collect_legacy() {
  local session="$1" host="$2" output_file="$3" response
  if [[ -z $host ]]; then
    if [[ $session == default ]]; then
      response="$(timeout 2s herdr agent list 2>/dev/null)" || return
    else
      response="$(timeout 2s herdr --session "$session" agent list 2>/dev/null)" || return
    fi
  else
    response="$(timeout 3s ssh -o BatchMode=yes -o ConnectTimeout=2 -o ConnectionAttempts=1 -- "$host" herdr agent list 2>/dev/null)" || return
  fi
  jq -ce --arg host "$host" --arg session "$session" '
    # An explicit rename wins. Otherwise the pane title names the work, which is
    # what a session with several agents in one repository needs: their working
    # directories are all the same, so the directory name labels them all alike.
    def title:
      ([.name] | map(select(type == "string") | sub("^>+\\s*"; "") | gsub("^\\s+|\\s+$"; ""))
        | map(select(. != "")) | .[0]) as $named
      | ([.terminal_title_stripped, .terminal_title]
          | map(select(type == "string") | sub("^>+\\s*"; "") | gsub("^\\s+|\\s+$"; ""))
          # "user@host:~/src" is the shell prompt echoing as a title, not a label.
          | map(select(. != "" and (test("^[^ @]+@[^ :]+:") | not))) | .[0]) as $titled
      | ($named // $titled);
    .result.agents | select(type == "array") | map({
      name: (title
        // (if ((.cwd // "") | length) > 0
            then (.cwd | rtrimstr("/") | split("/") | last)
            else null end)
        // .pane_id // "Agent"),
      status: (.agent_status // "unknown"),
      agent: (.agent // ""),
      # Identity the panel holds on to across polls: a pane keeps its id while
      # the status, title, and directory inside it keep changing.
      key: ([$host, $session,
             (if ((.pane_id // "") | length) > 0 then .pane_id else (.terminal_id // "") end)]
            | map(select(. != "")) | join("/")),
      paneId: (.pane_id // ""),
      # Where the pane started: stable enough to group and label by, while `cwd`
      # follows the agent into subdirectories.
      repo: ((.cwd // "") | rtrimstr("/") | split("/") | last),
      cwd: (.foreground_cwd // .cwd // ""),
      workspace: (.workspace_id // ""), tab: (.tab_id // ""),
      focused: (.focused == true),
      host: $host, session: $session, backend: "herdr"
    })' <<< "$response" > "$output_file" 2>/dev/null || { rm -f -- "$output_file"; return 1; }
  touch "$output_file.online"
}

# The running sessions of the local server. A session that is stopped has no
# server to answer, and a name that focus-agent.sh would reject is not passed
# back to herdr. Empty output leaves the caller on the default session, which is
# also what an older herdr without `session list --json` does.
local_sessions() {
  local response
  response="$(timeout 2s herdr session list --json 2>/dev/null)" || return 1
  jq -r '.sessions | select(type == "array") | .[]
    | select(.running == true) | .name | select(type == "string")
    | select(test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"))' <<< "$response" 2>/dev/null
}

collect_core() {
  local core response
  for core in herdr-core hc; do
    command -v "$core" >/dev/null 2>&1 || continue
    # ls starts a server on demand; polling must leave a stopped core stopped.
    timeout 1s "$core" server status --json >/dev/null 2>&1 || continue
    response="$(timeout 2s "$core" ls --json 2>/dev/null)" || continue
    jq -ce '
      .terminals | select(type == "array") | map(
        select((.state // "live") == "live") |
        (.status | if type == "object" then .state else . end) as $status |
        select(($status | type) == "string" and $status != "") |
        select((.address | type) == "string" and .address != "") |
        (.foreground.cwd // .cwd // "") as $cwd |
        ((.cwd // .foreground.cwd // "") | rtrimstr("/") | split("/") | last) as $repo |
        {
          name: (.name // .where // (if $repo != "" then $repo else .address end)),
          status: $status, terminalId: .address, paneId: "", cwd: $cwd, repo: $repo,
          # Core addresses are already unique per machine, which is what the
          # panel needs to keep a row selected across polls.
          key: .address,
          workspace: (.workspace // ""), tab: (.tab // ""),
          focused: (.focused == true),
          host: (.address | split("/") | .[0:-1] | join("/")),
          session: "default", backend: "core"
        }
      )' <<< "$response" > "$work_dir/core.json" 2>/dev/null || { rm -f -- "$work_dir/core.json"; continue; }
    remote_enabled="$(jq -r --slurpfile agents "$work_dir/core.json" '
      (if (.machines | type) == "array" then (.machines | length > 0) else false end)
      or any($agents[0][]; .host != "")' <<< "$response")"
    touch "$work_dir/core.json.online"
    return 0
  done
  return 1
}

remote_enabled=false
multi_session=false
# Core already aggregates its registered machines. Do not mix in the old server's
# stale agents or poll those machines a second time through remote-hosts.
if ! collect_core; then
  # `herdr --session` puts every named session behind its own server, so the
  # default one alone hides the agents of a `herdr --session work` user.
  mapfile -t sessions < <(local_sessions)
  (( ${#sessions[@]} > 1 )) && multi_session=true
  (( ${#sessions[@]} > 0 )) || sessions=(default)
  local_pids=()
  for session in "${sessions[@]}"; do
    collect_legacy "$session" "" "$work_dir/local-$session.json" &
    local_pids+=("$!")
  done
  remote_pids=()
  host_index=0
  if [[ -r $hosts_file ]]; then
    while IFS= read -r host || [[ -n $host ]]; do
      host="${host%%#*}"
      host="${host//[[:space:]]/}"
      [[ -n $host ]] || continue
      remote_enabled=true
      # A host is polled once, for the session it runs by default: listing the
      # sessions of every host would double the SSH round trips this poll makes.
      collect_legacy default "$host" "$work_dir/remote-$host_index.json" &
      remote_pids+=("$!")
      host_index=$((host_index + 1))
    done < "$hosts_file"
  fi
  for pid in "${local_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  for pid in "${remote_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
fi

any_online=false
compgen -G "$work_dir/*.online" >/dev/null && any_online=true
mapfile -t result_files < <(find "$work_dir" -maxdepth 1 -type f -name '*.json' -print)
if (( ${#result_files[@]} == 0 )); then agents='[]'; else agents="$(jq -cs 'add // []' "${result_files[@]}")"; fi

jq -cn --argjson online "$any_online" --argjson remoteEnabled "$remote_enabled" \
  --argjson multiSession "$multi_session" --argjson agents "$agents" '
  def rank: if .status == "blocked" or .status == "error" then 0 elif .status == "working" then 1 elif .status == "done" then 2 elif .status == "idle" then 3 else 4 end;
  {online: ($online or ($agents | length > 0)), remoteEnabled: $remoteEnabled,
   multiSession: $multiSession,
   total: ($agents | length),
   working: ($agents | map(select(.status == "working")) | length),
   blocked: ($agents | map(select(.status == "blocked")) | length),
   errors: ($agents | map(select(.status == "error")) | length),
   done: ($agents | map(select(.status == "done")) | length),
   idle: ($agents | map(select(.status == "idle")) | length),
   unknown: ($agents | map(select(.status | IN("working", "blocked", "error", "done", "idle") | not)) | length),
   agents: ($agents | sort_by(rank, .host, .session, .cwd, .name, .key))}'
