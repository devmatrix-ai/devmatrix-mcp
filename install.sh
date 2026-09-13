#!/usr/bin/env bash
# Connect the DevMatrix Workshop MCP server to your Claude Code.
#
# This script never sees your Workshop key.
#
#   The previous version took the key as argument 1. That put it in your shell
#   history and, for as long as the script ran, in the output of `ps` for every
#   other account on the machine -- `/proc/<pid>/cmdline` is world-readable on
#   Linux. It then passed the key VERBATIM to `claude mcp add`, so the literal
#   secret was written into Claude Code's config file and appeared a second
#   time in `ps`. A key that reaches an argument list has already leaked.
#
#   So the registration written here carries NO credential material at all --
#   not the key, not even the name of a variable that holds it. It names a
#   script: `mcp-headers`, installed next to your credentials, which the client
#   runs at connection time to resolve the key for whichever destination is
#   currently selected. Nothing this script writes is worth stealing, and the
#   key lives in one file outside every workspace, readable only by you.
#
#   Switching destinations is then one file, not a re-registration: the helper
#   reads `~/.config/devmatrix/destination` every time it connects.
#
#   MEASURED 2026-09-14, and worth knowing before you rely on it: if the helper
#   fails -- or is skipped, which is what happens in a workspace whose trust
#   dialog you have not accepted -- Claude Code connects to the destination
#   ANYWAY, with no Authorization header. It does not abort and it does not
#   retry. The gateway's 401 is what refuses; this script cannot.
#
# Prereqs:
#   - Claude Code installed (https://claude.com/claude-code)
#   - A Workshop API key for the destination you are connecting to, from that
#     destination's Workshop UI (Settings -> API Keys -> "Workshop key",
#     pick platform(s) + read/write)
#
# Usage:
#   ./install.sh <destination>          # local | dev | prod
set -euo pipefail

NAME="DevMatrix"

# The destinations are a CLOSED SET, and the key variable is named after the
# destination. Both halves matter.
#
# The previous version took the gateway URL as argument 2, unchecked, so one
# key could be pointed at any host at all -- including a host that is not
# DevMatrix. And it read one key for every destination, so a key issued for QA
# was sent to production the moment someone passed a different URL.
#
# A key is bound to exactly one destination. Selecting a destination is not
# authorisation for it. With one variable per destination, a key obtained for
# `dev` CANNOT be sent to `prod`: the prod registration does not read that
# variable, and there is no argument that makes it.
destination_url() {
  case "${1:-}" in
    local) printf 'http://localhost:8090/mcp\n' ;;
    dev)   printf 'https://mcp-dev.devmatrix.dev/mcp\n' ;;
    prod)  printf 'https://mcp.devmatrix.dev/mcp\n' ;;
    *)     return 1 ;;
  esac
}

destinations() { printf 'local dev prod\n'; }

key_variable() {
  destination_url "${1:-}" >/dev/null || return 1
  printf 'DEVMATRIX_WORKSHOP_KEY_%s\n' "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')"
}

# Outside every workspace, on purpose. A credential inside a project directory
# gets committed, gets archived, gets shared with the repository.
credential_dir() {
  printf '%s\n' "${DEVMATRIX_CREDENTIALS_DIR:-$HOME/.config/devmatrix}"
}

credential_file() {
  destination_url "${1:-}" >/dev/null || return 1
  printf '%s/%s.env\n' "$(credential_dir)" "$1"
}

# Where Claude Code keeps its USER-scope registration: one entry, valid in
# every workspace. Measured 2026-09-14: a `headersHelper` works at this scope,
# so the destination can be switched by editing one file instead of
# re-registering per project.
user_config() {
  printf '%s/.claude.json\n' "${CLAUDE_CONFIG_DIR:-$HOME}"
}

# The helper is COPIED next to the credentials, not referenced where it sits.
# A checkout can be moved or deleted; the credential directory is the one place
# this design already requires to be stable and private.
helper_destination() {
  printf '%s/mcp-headers\n' "$(credential_dir)"
}

# The registration this script writes, as a value, so a test can read what
# would be written without writing it.
#
# It is written as JSON rather than built as a `claude mcp add` command line
# because that command HAS NO FLAG for a headers helper -- measured 2026-09-14,
# `claude mcp add --help` does not mention one -- and because the config file
# is the artifact the client actually reads.
#
# Nothing in here is a secret, by construction: it names a script, and the
# script reads the key at connection time. The key never enters this file, this
# process, or this terminal.
registration_json() {
  local destination="$1" url
  url="$(destination_url "$destination")" || return 1
  printf '{"type":"http","url":"%s","headersHelper":"%s"}\n' \
    "$url" "$(helper_destination)"
}

# One small edit to a large live file. Atomic (write elsewhere, rename over),
# with a timestamped backup kept at the same private mode, and every other key
# preserved untouched.
write_registration() {
  local config="$1" name="$2" destination="$3" entry
  entry="$(registration_json "$destination")" || return 1
  local runtime
  if command -v python3 >/dev/null 2>&1; then runtime=python3
  elif command -v node >/dev/null 2>&1; then runtime=node
  else
    echo "❌ Neither python3 nor node is available to update ${config}." >&2
    echo "   Install either one, or add the entry by hand (README, 'Manual')." >&2
    return 1
  fi
  if [ "$runtime" = python3 ]; then
    python3 - "$config" "$name" "$entry" <<'PYEOF'
import json, os, sys, tempfile, time
config, name, entry = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
data = {}
if os.path.exists(config):
    with open(config) as fh:
        data = json.load(fh)
    backup = f"{config}.devmatrix-{time.strftime('%Y%m%d%H%M%S')}.bak"
    with open(backup, "w") as fh:
        json.dump(data, fh)
    os.chmod(backup, 0o600)
data.setdefault("mcpServers", {})[name] = entry
directory = os.path.dirname(config) or "."
fd, tmp = tempfile.mkstemp(dir=directory)
with os.fdopen(fd, "w") as fh:
    json.dump(data, fh, indent=2)
os.chmod(tmp, 0o600)
os.replace(tmp, config)
PYEOF
  else
    node -e '
const fs = require("fs"), os = require("os"), path = require("path");
const [config, name, entry] = process.argv.slice(1);
let data = {};
if (fs.existsSync(config)) {
  data = JSON.parse(fs.readFileSync(config, "utf8"));
  const stamp = new Date().toISOString().replace(/[-:TZ.]/g, "").slice(0, 14);
  const backup = `${config}.devmatrix-${stamp}.bak`;
  fs.writeFileSync(backup, JSON.stringify(data), { mode: 0o600 });
}
(data.mcpServers ||= {})[name] = JSON.parse(entry);
const tmp = path.join(path.dirname(config) || ".", `.devmatrix-${process.pid}.tmp`);
fs.writeFileSync(tmp, JSON.stringify(data, null, 2), { mode: 0o600 });
fs.renameSync(tmp, config);
' "$config" "$name" "$entry"
  fi
}

# A credential file the rest of the machine can read is not a credential file.
# Absent is fine -- this script does not need it and will tell you how to make
# it. Present and loose is a refusal: the fix is one command, and continuing
# would be reporting success over a leak.
assert_private() {
  local file="$1" mode
  [ -e "$file" ] || return 0
  mode="$(stat -c '%a' "$file" 2>/dev/null || stat -f '%Lp' "$file" 2>/dev/null || echo "")"
  [ -n "$mode" ] || return 0
  mode="$(printf '%03d' "$((10#$mode))" 2>/dev/null || printf '%s' "$mode")"
  case "$mode" in
    ???) [ "${mode:1:2}" = "00" ] && return 0 ;;
  esac
  echo "❌ ${file} is readable by other accounts on this machine (mode ${mode})." >&2
  echo "   Fix it, then re-run:  chmod 600 ${file}" >&2
  return 1
}

usage() {
  echo "Usage: ./install.sh <destination>   # $(destinations)" >&2
  echo "  The key is NOT an argument. It goes in the file this prints." >&2
}

main() {
  local destination="${1:-}" url variable file

  if [ "$#" -gt 1 ]; then
    echo "❌ Too many arguments. The gateway URL is not configurable: each" >&2
    echo "   destination has one, and a key is bound to one destination." >&2
    usage
    return 2
  fi
  if ! url="$(destination_url "$destination")"; then
    # Naming the bad argument helps -- unless the bad argument is the key,
    # which is exactly what someone running the OLD usage would pass. Echoing
    # it would put the secret in this terminal, in a CI log, in a bug report.
    # So a value that could be a credential is described, never quoted.
    case "$destination" in
      "")           : ;;
      dm_live_*|dm_test_*)
        echo "❌ That is a Workshop key. The key is no longer an argument:" >&2
        echo "   it would land in your shell history and in ps. Pass a" >&2
        echo "   destination instead; the key goes in a file this prints." >&2 ;;
      *)
        if [ "${#destination}" -le 32 ] && [[ "$destination" =~ ^[A-Za-z0-9_.:/-]+$ ]]; then
          echo "❌ Unknown destination '${destination}'." >&2
        else
          echo "❌ Unknown destination (not printed: it may be a secret)." >&2
        fi ;;
    esac
    usage
    return 2
  fi
  if ! command -v claude >/dev/null 2>&1; then
    echo "❌ 'claude' CLI not found. Install Claude Code first:" >&2
    echo "   https://claude.com/claude-code" >&2
    return 1
  fi

  variable="$(key_variable "$destination")"
  file="$(credential_file "$destination")"
  assert_private "$file" || return 1

  # Idempotent: drop any existing registration before writing the new one, so
  # switching destinations never leaves the previous destination's entry
  # behind at another scope.
  if claude mcp list 2>/dev/null | grep -q "^${NAME}\b"; then
    echo "ℹ️  Replacing existing '${NAME}' MCP registration…"
    claude mcp remove "$NAME" >/dev/null 2>&1 || true
  fi

  # The helper is what resolves the key at connection time. It is installed
  # next to the credentials, mode 700: a script that reads a secret and is
  # writable by someone else is a way to steal the secret.
  local helper_source helper_target destination_file config
  helper_source="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mcp-headers"
  helper_target="$(helper_destination)"
  if [ ! -f "$helper_source" ]; then
    echo "❌ mcp-headers is missing next to install.sh; this checkout is incomplete." >&2
    return 1
  fi
  mkdir -p "$(credential_dir)"
  chmod 700 "$(credential_dir)" 2>/dev/null || true
  cp "$helper_source" "$helper_target"
  chmod 700 "$helper_target"

  # ONE file names the destination, and the helper only ever reads it. Writing
  # it here is a human act -- you typed the destination on the command line.
  # Once the destination selector exists, the selector is what changes it, and
  # it is still this one file.
  destination_file="$(credential_dir)/destination"
  printf '%s\n' "$destination" > "$destination_file"
  chmod 600 "$destination_file"

  config="$(user_config)"
  write_registration "$config" "$NAME" "$destination" || return 1

  echo "✅ Registered DevMatrix Workshop MCP '${NAME}' at ${url}"
  echo "   The registration names ${helper_target}, not a key."
  echo "   Destination: ${destination_file}"
  echo
  if [ -e "$file" ]; then
    echo "   Key file: ${file}"
  else
    echo "   Put your ${destination} Workshop key in ${file}:"
    echo "     touch ${file} && chmod 600 ${file}"
    echo "     # then add one line:  ${variable}=dm_live_…"
  fi
  echo "   Nothing to export and nothing to source: the helper reads that file"
  echo "   when Claude Code connects."
  echo
  # A measured failure mode, said out loud rather than discovered later.
  echo "⚠️  In a workspace where you have NOT accepted the trust dialog, Claude"
  echo "   Code does not run the helper at all and connects with no key; the"
  echo "   gateway then answers 401. Accept the dialog once per workspace."
  echo
  echo "   Check the key resolves:  ${helper_target}"
  echo "   Verify:  claude mcp list"
  echo "   Tools:   list_platforms · list_specs · get_spec (.dmx) · list_wiki ·"
  echo "            get_wiki (.md) · validate_spec · save_spec · upload_wiki"
  echo "   Remove:  claude mcp remove ${NAME}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
