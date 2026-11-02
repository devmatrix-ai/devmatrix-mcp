#!/usr/bin/env bash
# Connect the DevMatrix Workshop MCP server to your Claude Code.
#
# This script never sees a credential, and neither does the registration it
# writes. The gateway admits OAuth access tokens only: the first time Claude
# Code connects, it reads the gateway's 401 challenge, discovers the
# authorization server from it and opens your browser to sign in to DevMatrix.
# Claude Code keeps the resulting token itself.
#
# So the registration is the gateway URL and nothing else -- no Authorization
# header, no headers helper. Either one would be worse than nothing: the
# gateway refuses a Workshop API key by kind (401 OAUTH_REQUIRED), and a static
# header turns the client's OAuth sign-in off, so the connection could never
# authenticate at all.
#
# Prereqs:
#   - Claude Code installed (https://claude.com/claude-code)
#   - A DevMatrix account on the destination you connect to
#
# Usage:
#   ./install.sh                        # registers DevMatrix (mcp.devmatrix.dev)
set -euo pipefail

NAME="DevMatrix"

# The destinations are a CLOSED SET with one member. The URL is not an
# argument: a free-form URL would let a typo, or a pasted link, send the
# sign-in to a host that is not DevMatrix.
destination_url() {
  case "${1:-}" in
    prod)  printf 'https://mcp.devmatrix.dev/mcp\n' ;;
    *)     return 1 ;;
  esac
}

destinations() { printf 'prod\n'; }

# What runs when no destination is named.
DEFAULT_DESTINATION="prod"

usage() {
  echo "Usage: ./install.sh [destination]   # $(destinations); default ${DEFAULT_DESTINATION}" >&2
  echo "  No key and no URL: Claude Code signs you in through your browser." >&2
}

main() {
  local destination="${1-$DEFAULT_DESTINATION}" url

  if [ "$#" -gt 1 ]; then
    echo "❌ Too many arguments. The gateway URL is not configurable: each" >&2
    echo "   destination has one, and there is no key to pass." >&2
    usage
    return 2
  fi
  if ! url="$(destination_url "$destination")"; then
    # Someone following the OLD instructions passes a Workshop key here.
    # Naming the bad argument would put that secret in this terminal, in a CI
    # log, in a bug report -- so a value that could be a credential is
    # described, never quoted.
    case "$destination" in
      "")           : ;;
      dm_live_*|dm_test_*)
        echo "❌ That is a Workshop key. This connector no longer uses one:" >&2
        echo "   the gateway signs you in with OAuth. Revoke the key in the" >&2
        echo "   Workshop if it was created only for this, and pass a destination." >&2 ;;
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

  # Idempotent: drop any existing registration first, at whichever scope it
  # sits, so switching destinations never leaves the previous one behind. That also
  # removes an entry left by an older version of this script, which named a
  # headers helper -- the helper's static header would keep OAuth switched off.
  if claude mcp list 2>/dev/null | grep -q "^${NAME}\b"; then
    echo "ℹ️  Replacing existing '${NAME}' MCP registration…"
    claude mcp remove "$NAME" >/dev/null 2>&1 || true
  fi

  claude mcp add --transport http --scope user "$NAME" "$url"

  echo "✅ Registered DevMatrix Workshop MCP '${NAME}' at ${url}"
  echo "   No credential is stored by this script. The first time Claude Code"
  echo "   connects it opens your browser to sign in to DevMatrix (or run /mcp"
  echo "   in Claude Code and choose ${NAME} → Authenticate)."
  local legacy="${DEVMATRIX_CREDENTIALS_DIR:-$HOME/.config/devmatrix}"
  if [ -e "${legacy}/mcp-headers" ] || [ -e "${legacy}/destination" ]; then
    echo
    echo "   ${legacy} holds files from the key-based connector (mcp-headers,"
    echo "   destination, *.env). Nothing reads them any more; they were left in"
    echo "   place. Delete them, and revoke any Workshop key created only for MCP."
  fi
  echo
  echo "   Verify:  claude mcp list"
  echo "   Tools:   https://github.com/devmatrix-ai/devmatrix-mcp#tools"
  echo "   Remove:  claude mcp remove ${NAME}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
