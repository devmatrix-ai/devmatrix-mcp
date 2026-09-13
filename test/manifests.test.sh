#!/usr/bin/env bash
# Guards for the files this repository ships to users.
#
# Every one of them is a file a user copies into a project or hands to a
# client. The question each leg asks is the same: after copying, is there a
# secret in it, and is there anything inviting a key from one destination into
# another destination's slot?
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
PASS=0
FAIL=0
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; }
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "esperado: $3 / obtenido: $2"; fi; }

echo "manifiestos — nada de lo que se publica lleva una credencial"

# Non-vacuous: these legs are worthless if they scan nothing.
TRACKED="$(git ls-files)"
check "hay archivos versionados que auditar (no vacuo)" "$([ "$(wc -l <<< "$TRACKED")" -ge 5 ] && echo si || echo no)" "si"

# 1. No literal key anywhere in the tree, in ANY of the shapes the product
#    mints. A placeholder that LOOKS like a key is still a key-shaped string a
#    user will leave in place.
hits=0
while IFS= read -r f; do
  if grep -qE 'dm_(live|test)_[A-Za-z0-9_]' "$f" 2>/dev/null; then
    # `dm_live_…` naming the FORMAT in prose is not a credential; a value in a
    # config slot is. Only config files are judged here.
    case "$f" in
      *.json|*.json.example) hits=$((hits + 1)); echo "      $f"; ;;
    esac
  fi
done <<< "$TRACKED"
check "ningún archivo de configuración lleva una cadena con forma de clave" "$hits" "0"

# 2. The example a user copies into a project names a SCRIPT, never a key and
#    never a variable that holds one. Measured 2026-09-14: `${VAR}` expands
#    inside `headersHelper`, so the example can stay portable and committable.
helper="$(python3 -c 'import json;print(json.load(open(".mcp.json.example"))["mcpServers"]["DevMatrix"].get("headersHelper",""))')"
check "el ejemplo de .mcp.json nombra el helper" "$helper" '${HOME}/.config/devmatrix/mcp-headers'

# 3. And it carries no Authorization header of any kind. Two producers of the
#    same header would be two authorities over one credential: measured the
#    same day, a `${VAR}` header expands in a workspace where the helper is
#    NOT run, so leaving both in place is a path for a stale variable to reach
#    a destination the selected one is not.
hdrs="$(python3 -c 'import json;print(json.dumps(json.load(open(".mcp.json.example"))["mcpServers"]["DevMatrix"].get("headers","")))')"
check "y no lleva ningún header de autorización" "$hdrs" '""'

# 3b. The helper the example names is the one this repository ships.
if [ -x "./mcp-headers" ]; then
  pass "el helper que nombra el ejemplo existe en el repo y es ejecutable"
else
  fail "el helper que nombra el ejemplo existe en el repo y es ejecutable" \
    "./mcp-headers no existe o no es ejecutable"
fi

# 4. The plugin reads its key from a slot named for the destination it connects
#    to, and from no other slot.
slots="$(python3 -c 'import json;print(" ".join(sorted(json.load(open("devmatrix/.claude-plugin/plugin.json"))["userConfig"])))')"
check "el plugin declara exactamente una ranura de clave" "$slots" "api_key_dev"
purl="$(python3 -c 'import json;print(json.load(open("devmatrix/.claude-plugin/plugin.json"))["mcpServers"]["DevMatrix"]["url"])')"
pauth="$(python3 -c 'import json;print(json.load(open("devmatrix/.claude-plugin/plugin.json"))["mcpServers"]["DevMatrix"]["headers"]["Authorization"])')"
case "$purl" in *mcp-dev.devmatrix.dev*) pwant="api_key_dev" ;; *mcp.devmatrix.dev*) pwant="api_key_prod" ;; *localhost*) pwant="api_key_local" ;; *) pwant="<desconocido>" ;; esac
check "la ranura que lee el header es la del gateway al que apunta" "$pauth" "Bearer \${user_config.${pwant}}"

# 5. The key slot is marked sensitive. Without it the value lands in
#    settings.json in plaintext.
sens="$(python3 -c 'import json;print(json.load(open("devmatrix/.claude-plugin/plugin.json"))["userConfig"]["api_key_dev"].get("sensitive"))')"
check "la ranura está marcada sensitive" "$sens" "True"

# 6. The description does not promise a keychain it does not have.
#
#    Measured 2026-09-13 against the Claude Code plugin reference: a sensitive
#    userConfig value goes to the macOS Keychain ONLY on macOS, and falls back
#    to a plaintext file in the home directory -- which is also where it goes
#    on every other platform, Linux included. The previous text said "Stored in
#    your OS keychain, never in plaintext". On the machine most users run, both
#    halves of that sentence were false, and a false promise about where a
#    secret rests is the kind a user plans around.
desc="$(python3 -c 'import json;print(json.load(open("devmatrix/.claude-plugin/plugin.json"))["userConfig"]["api_key_dev"]["description"])')"
if grep -qiE 'never in plaintext|stored in your OS keychain' <<< "$desc"; then
  fail "la descripción no promete un llavero que no siempre existe" "sigue afirmándolo"
else
  pass "la descripción no promete un llavero que no siempre existe"
fi
if grep -qi 'keychain' <<< "$desc" && grep -qiE 'otherwise|where that is available' <<< "$desc"; then
  pass "  y nombra el caso en que NO hay llavero"
else
  fail "  y nombra el caso en que NO hay llavero" "$desc"
fi

# 7. The two manifests agree on the version they publish.
pv="$(python3 -c 'import json;print(json.load(open("devmatrix/.claude-plugin/plugin.json"))["version"])')"
mv="$(python3 -c 'import json;print(json.load(open(".claude-plugin/marketplace.json"))["plugins"][0]["version"])')"
check "plugin.json y marketplace.json publican la misma versión" "$pv" "$mv"

# 8. install.sh takes no key. The old signature is gone from the file itself,
#    including from its own usage text, so nobody copies it back out of a
#    comment.
if grep -qE '\./install\.sh <dm_live' install.sh; then
  fail "install.sh ya no documenta la clave como argumento"
else
  pass "install.sh ya no documenta la clave como argumento"
fi
if grep -qE '^\s*KEY="\$\{1' install.sh; then
  fail "install.sh ya no lee la clave desde un argumento"
else
  pass "install.sh ya no lee la clave desde un argumento"
fi

# 9. The README is an instruction sheet. Every command in it is a command
#    somebody will paste, so a key-shaped placeholder is a key-shaped value in
#    somebody's history. Naming the FORMAT in prose (`dm_live_…`, with the
#    ellipsis) is not a value and is deliberately still allowed.
if grep -qE 'dm_(live|test)_[A-Za-z0-9_]' README.md; then
  fail "el README no trae un marcador con forma de clave" "$(grep -nE 'dm_(live|test)_[A-Za-z0-9_]' README.md | head -3)"
else
  pass "el README no trae un marcador con forma de clave"
fi
if grep -qE '\./install\.sh +dm_' README.md; then
  fail "el README no documenta la clave como argumento de install.sh"
else
  pass "el README no documenta la clave como argumento de install.sh"
fi

# 10. And it does not repeat the keychain promise the platform does not keep.
if grep -qiE 'never in plaintext|encrypted in your OS keychain' README.md; then
  fail "el README no promete un llavero cifrado en toda plataforma" "$(grep -niE 'never in plaintext|encrypted in your OS keychain' README.md | head -2)"
else
  pass "el README no promete un llavero cifrado en toda plataforma"
fi

# 11. The manual registration it documents must be the one that holds no
#     secret. It is no longer a command line -- `claude mcp add` has no flag for
#     a headers helper -- so the subject is the JSON block the README shows, and
#     what it must NOT contain is any Authorization header at all.
if grep -qF -- '"headersHelper": "/home/you/.config/devmatrix/mcp-headers"' README.md; then
  pass "el registro manual del README nombra el helper"
else
  fail "el registro manual del README nombra el helper"
fi
if grep -qF -- 'Authorization: Bearer ${DEVMATRIX_WORKSHOP_KEY' README.md; then
  fail "y el README ya no documenta un header de autorización con variable" \
    "sobrevive la forma vieja: dos autoridades sobre una credencial"
else
  pass "y el README ya no documenta un header de autorización con variable"
fi
if grep -qF -- 'set -a; . ~/.config/devmatrix' README.md; then
  fail "y el README ya no pide exportar la clave al entorno" \
    "el helper la lee del archivo; exportarla la deja en el entorno de todo hijo"
else
  pass "y el README ya no pide exportar la clave al entorno"
fi

echo
echo "  pass ${PASS}  ·  fail ${FAIL}"
[ "$FAIL" -eq 0 ]
