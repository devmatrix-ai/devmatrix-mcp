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
#   So the registration written here carries a VARIABLE REFERENCE, not a
#   secret: `Authorization: Bearer ${DEVMATRIX_WORKSHOP_KEY_DEV}`. Claude Code
#   expands it from the environment when it reads the config. Nothing this
#   script writes is worth stealing, and the key lives in one file outside
#   every workspace, readable only by you.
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

# The exact registration command. It is built here, as a value, so a test can
# read what would be run without running it.
#
# The header is SINGLE-QUOTED in the emitted form and built with an escaped
# `${` here: what reaches `claude mcp add` is the eleven characters of the
# variable reference, never the key. If this ever expands locally, the config
# file gains a plaintext secret and this script gains a reason to have read
# one.
mcp_add_argv() {
  local destination="$1" url variable
  url="$(destination_url "$destination")" || return 1
  variable="$(key_variable "$destination")" || return 1
  printf '%s\n' mcp add --transport http "$NAME" "$url" \
    --header "Authorization: Bearer \${${variable}}"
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

  # Idempotent: drop any existing registration before re-adding, so switching
  # destinations never errors on a duplicate name -- and never leaves the
  # previous destination's entry behind.
  if claude mcp list 2>/dev/null | grep -q "^${NAME}\b"; then
    echo "ℹ️  Replacing existing '${NAME}' MCP registration…"
    claude mcp remove "$NAME" >/dev/null 2>&1 || true
  fi

  local argv=()
  while IFS= read -r line; do argv+=("$line"); done < <(mcp_add_argv "$destination")
  claude "${argv[@]}"

  echo "✅ Registered DevMatrix Workshop MCP '${NAME}' at ${url}"
  echo "   The registration holds \${${variable}}, not a key."
  echo
  if [ -e "$file" ]; then
    echo "   Key file: ${file}"
  else
    echo "   Put your ${destination} Workshop key in ${file}:"
    echo "     mkdir -p $(credential_dir) && touch ${file} && chmod 600 ${file}"
    echo "     # then add one line:  ${variable}=dm_live_…"
  fi
  echo "   Load it before starting Claude Code:  set -a; . ${file}; set +a"
  echo
  echo "   Verify:  claude mcp list"
  echo "   Tools:   list_platforms · list_specs · get_spec (.dmx) · list_wiki ·"
  echo "            get_wiki (.md) · validate_spec · save_spec · upload_wiki"
  echo "   Remove:  claude mcp remove ${NAME}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
