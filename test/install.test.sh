#!/usr/bin/env bash
# Guards for the credential boundary of install.sh.
#
# The subject is not "does the script run". It is: can a Workshop key reach a
# place it must not reach -- an argument list, a config file, another
# destination's registration? Every leg below drives the REAL `main` with a
# recording `claude` first on PATH and a HOME of its own, so what is asserted is
# the artifact the script actually produces: the JSON entry it writes into the
# user-scope config, plus the argv of every CLI call it still makes.
#
# No network, no real CLI, no real key: the fixture key is a literal that only
# has to be recognisable in a recording.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; }
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "esperado: $3 / obtenido: $2"; fi; }

# A sandbox with a recording `claude` on PATH and a HOME of its own.
sandbox() {
  SANDBOX="$(mktemp -d)"
  mkdir -p "$SANDBOX/bin" "$SANDBOX/home" "$SANDBOX/creds"
  RECORD="$SANDBOX/claude.argv"
  : > "$RECORD"
  cat > "$SANDBOX/bin/claude" <<'FAKE'
#!/usr/bin/env bash
# Records argv one argument per line, with a separator per invocation.
{ printf '== %s\n' "$1"; printf '%s\n' "$@"; } >> "$CLAUDE_RECORD"
# `mcp list` answers with nothing registered unless the test says otherwise.
if [ "${1:-}" = "mcp" ] && [ "${2:-}" = "list" ]; then
  printf '%s' "${CLAUDE_MCP_LIST:-}"
fi
exit 0
FAKE
  chmod +x "$SANDBOX/bin/claude"
}

teardown() { [ -n "${SANDBOX:-}" ] && rm -rf "$SANDBOX"; }

# Run install.sh as a real process, with the sandbox in front of PATH.
run_install() {
  OUT="$(
    PATH="$SANDBOX/bin:$PATH" \
    HOME="$SANDBOX/home" \
    CLAUDE_RECORD="$RECORD" \
    DEVMATRIX_CREDENTIALS_DIR="$SANDBOX/creds" \
    DEVMATRIX_WORKSHOP_KEY_DEV="$FIXTURE_KEY" \
    DEVMATRIX_WORKSHOP_KEY_PROD="$FIXTURE_KEY" \
    DEVMATRIX_WORKSHOP_KEY_LOCAL="$FIXTURE_KEY" \
    CLAUDE_MCP_LIST="${MCP_LIST:-}" \
    bash "$ROOT/install.sh" "$@" 2>&1
  )"
  RC=$?
  return 0
}

FIXTURE_KEY="dm_live_FIXTUREKEYNEVERINARGV"

# The artifact this script now produces is a JSON entry in the user-scope
# config, not a command line: `claude mcp add` has no flag for a headers
# helper. So the subject of these legs is that file.
CONFIG_OF() { printf '%s/.claude.json\n' "$SANDBOX/home"; }
entry_field() {
  python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
e=d.get('mcpServers',{}).get('DevMatrix')
print('' if e is None else e.get(sys.argv[2],''))
" "$(CONFIG_OF)" "$1" 2>/dev/null
}
config_text() { cat "$(CONFIG_OF)" 2>/dev/null; }


echo "install.sh — la credencial no llega a un argumento, a un archivo, ni a otro destino"

# 1. Nothing the installer writes is worth stealing: the config names a
#    helper, and the key that IS in the environment reaches neither the
#    config, nor the CLI argv, nor the terminal.
sandbox
run_install dev
check "el registro se emite con rc 0" "$RC" "0"
# The registration used to carry a variable reference; it now carries no
# credential material of any kind, not even a variable name. It names a script.
if [ -n "$(entry_field headersHelper)" ] && [ -z "$(entry_field headers)" ]; then
  pass "el registro nombra un helper y no lleva header de autorización alguno"
else
  fail "el registro nombra un helper y no lleva header de autorización alguno" \
    "helper='$(entry_field headersHelper)' headers='$(entry_field headers)'"
fi
if grep -qF "$FIXTURE_KEY" "$(CONFIG_OF)"; then
  fail "la clave del entorno NO aparece en el config escrito" "apareció en $(CONFIG_OF)"
else
  pass "la clave del entorno NO aparece en el config escrito"
fi
if grep -qF "$FIXTURE_KEY" "$RECORD"; then
  fail "la clave del entorno NO aparece en el argv grabado" "apareció en $RECORD"
else
  pass "la clave del entorno NO aparece en el argv grabado"
fi
if grep -qF "$FIXTURE_KEY" <<< "$OUT"; then
  fail "la clave NO aparece en la salida al usuario"
else
  pass "la clave NO aparece en la salida al usuario"
fi
teardown

# 2. One destination per registration, and the key variable is nowhere in it.
#    The registration used to carry ${DEVMATRIX_WORKSHOP_KEY_<DEST>} verbatim.
#    It no longer carries any variable at all: it names the helper, and the
#    helper DERIVES the variable from the destination file. That is a stronger
#    boundary, so this asserts the stronger thing -- the written config cannot
#    name a second destination even by accident, because it names none.
for pair in "local:http://localhost:8090/mcp" \
            "dev:https://mcp-dev.devmatrix.dev/mcp" \
            "prod:https://mcp.devmatrix.dev/mcp"; do
  dest="${pair%%:*}"; want_url="${pair#*:}"
  sandbox
  run_install "$dest"
  check "$dest registra su propia URL" "$(entry_field url)" "$want_url"
  check "$dest deja el destino escrito en un solo archivo" \
    "$(cat "$SANDBOX/creds/destination" 2>/dev/null)" "$dest"
  check "$dest apunta el helper al lado de las credenciales" \
    "$(entry_field headersHelper)" "$SANDBOX/creds/mcp-headers"
  if [ -x "$SANDBOX/creds/mcp-headers" ]; then
    pass "  y el helper quedó instalado y ejecutable"
  else
    fail "  y el helper quedó instalado y ejecutable" "no existe o no es ejecutable"
  fi
  check "  con modo 700, no legible por otros" \
    "$(stat -c '%a' "$SANDBOX/creds/mcp-headers" 2>/dev/null)" "700"

  others=0
  for other in "http://localhost:8090/mcp" "https://mcp-dev.devmatrix.dev/mcp" \
               "https://mcp.devmatrix.dev/mcp"; do
    [ "$other" = "$want_url" ] && continue
    config_text | grep -qF "$other" && others=$((others + 1))
  done
  check "$dest no deja rastro de ningún otro destino en el config" "$others" "0"

  variables=0
  for v in DEVMATRIX_WORKSHOP_KEY_LOCAL DEVMATRIX_WORKSHOP_KEY_DEV DEVMATRIX_WORKSHOP_KEY_PROD; do
    config_text | grep -qF "$v" && variables=$((variables + 1))
  done
  check "$dest no escribe NINGUNA variable de clave en el config" "$variables" "0"
  teardown
done

# 3. The gateway is not an argument: an arbitrary URL is refused and the CLI is
#    never reached.
sandbox
run_install https://mcp.attacker.example/mcp
check "una URL arbitraria como destino se rechaza" "$RC" "2"
check "  y el CLI no se invocó" "$(wc -l < "$RECORD" | tr -d ' ')" "0"
teardown

# 4. A second argument is refused: one destination, one gateway.
sandbox
run_install dev https://mcp.attacker.example/mcp
check "un segundo argumento se rechaza" "$RC" "2"
check "  y el CLI no se invocó" "$(wc -l < "$RECORD" | tr -d ' ')" "0"
teardown

# 5. The old usage -- the key as argument 1 -- is refused WITHOUT echoing it.
sandbox
run_install "$FIXTURE_KEY"
check "la vieja forma de uso (clave como arg 1) se rechaza" "$RC" "2"
if grep -qF "$FIXTURE_KEY" <<< "$OUT"; then
  fail "  y el rechazo no repite la clave" "la salida la contiene"
else
  pass "  y el rechazo no repite la clave"
fi
check "  y el CLI no se invocó" "$(wc -l < "$RECORD" | tr -d ' ')" "0"
teardown

# 6. No argument at all: usage, refusal, no CLI.
sandbox
run_install
check "sin argumentos se rechaza" "$RC" "2"
check "  y el CLI no se invocó" "$(wc -l < "$RECORD" | tr -d ' ')" "0"
teardown

# 7. A credential file the rest of the machine can read stops the install.
sandbox
printf 'DEVMATRIX_WORKSHOP_KEY_DEV=%s\n' "$FIXTURE_KEY" > "$SANDBOX/creds/dev.env"
chmod 644 "$SANDBOX/creds/dev.env"
run_install dev
check "un archivo de credencial legible por otros se rechaza" "$RC" "1"
check "  y el CLI no se invocó" "$(wc -l < "$RECORD" | tr -d ' ')" "0"
if grep -qF "chmod 600" <<< "$OUT"; then pass "  y el rechazo nombra el arreglo exacto"; else fail "  y el rechazo nombra el arreglo exacto"; fi
teardown

# 8. The same file at 600 is accepted, and its CONTENT is never read.
sandbox
printf 'DEVMATRIX_WORKSHOP_KEY_DEV=%s\n' "$FIXTURE_KEY" > "$SANDBOX/creds/dev.env"
chmod 600 "$SANDBOX/creds/dev.env"
run_install dev
check "el mismo archivo en 600 se acepta" "$RC" "0"
if grep -qF "$FIXTURE_KEY" "$RECORD" || grep -qF "$FIXTURE_KEY" <<< "$OUT"; then
  fail "  y su contenido nunca se lee ni se repite"
else
  pass "  y su contenido nunca se lee ni se repite"
fi
teardown

# 9. Switching destination leaves NOTHING of the previous one. The old leg
#    asserted an ordering between two CLI calls; there is only one writer now,
#    so the property worth asserting is the outcome: one entry, the new
#    destination, and no trace of the old URL anywhere in the file.
sandbox
run_install dev
check "primer alta: dev" "$(entry_field url)" "https://mcp-dev.devmatrix.dev/mcp"
MCP_LIST="DevMatrix: https://mcp-dev.devmatrix.dev/mcp"
run_install prod
unset MCP_LIST
if grep -qF 'remove' "$RECORD"; then
  pass "al cambiar de destino se remueve el registro anterior"
else
  fail "al cambiar de destino se remueve el registro anterior" "$(tr '\n' '|' < "$RECORD")"
fi
check "  y el registro final apunta al destino nuevo" \
  "$(entry_field url)" "https://mcp.devmatrix.dev/mcp"
if config_text | grep -qF "mcp-dev.devmatrix.dev"; then
  fail "  y no queda rastro del destino anterior en el config" "sobrevivió la URL de dev"
else
  pass "  y no queda rastro del destino anterior en el config"
fi
check "  y el archivo de destino dice el nuevo" \
  "$(cat "$SANDBOX/creds/destination" 2>/dev/null)" "prod"
check "  y sigue habiendo UNA sola entrada DevMatrix" \
  "$(config_text | grep -c '"DevMatrix"')" "1"

# 10. The registration the installer writes and the file the helper reads are
#     the same two files, end to end: the helper resolves a key through exactly
#     what install.sh just set up. Without this, both halves could be correct
#     about different paths.
printf 'DEVMATRIX_WORKSHOP_KEY_PROD=%s\n' "$FIXTURE_KEY" > "$SANDBOX/creds/prod.env"
chmod 600 "$SANDBOX/creds/prod.env"
resolved="$(DEVMATRIX_CREDENTIALS_DIR="$SANDBOX/creds" HOME="$SANDBOX/home" \
  bash "$(entry_field headersHelper)" 2>/dev/null)"
check "el helper que instaló resuelve la clave del destino que escribió" \
  "$resolved" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
teardown

# --- El conjunto cerrado tiene DOS declaraciones, y nadie las ataba ----------
#
# `mcp-headers` decide qué destino acepta con DESTINATIONS; `install.sh` decide
# cuál ofrece con destinations(). Son dos copias del mismo conjunto cerrado, en
# dos archivos, sin nada en el medio: si el instalador acepta una palabra que el
# helper no conoce, la escribe igual y el helper después refusa con rc 3 — un
# destino elegido por el usuario que no sirve para nada, descubierto al conectar.
#
# Se comparan por CONJUNTO DE NOMBRES, no por conteo: dos listas de largo 3
# pueden diferir en una palabra y restar da cero.
helper_set="$(grep -m1 -E '^DESTINATIONS="[^"]*"$' "$ROOT/mcp-headers" \
  | sed 's/^DESTINATIONS="//; s/"$//' | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ')"
install_set="$(bash -c 'source "$1" >/dev/null 2>&1 || true; destinations' _ "$ROOT/install.sh" 2>/dev/null \
  | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ')"
check "el helper declara un conjunto de destinos no vacío" \
  "$([ -n "${helper_set// /}" ] && echo si || echo no)" "si"
check "install.sh ofrece exactamente los destinos que el helper acepta" \
  "$install_set" "$helper_set"

echo
echo "  pass ${PASS}  ·  fail ${FAIL}"
[ "$FAIL" -eq 0 ]
