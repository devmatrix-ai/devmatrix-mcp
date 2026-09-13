#!/usr/bin/env bash
# Guards for the credential boundary of install.sh.
#
# The subject is not "does the script run". It is: can a Workshop key reach a
# place it must not reach -- an argument list, a config file, another
# destination's registration? Every leg below drives the REAL `main` with a
# recording `claude` first on PATH, so what is asserted is the exact argv the
# real CLI would have received.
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

echo "install.sh — la credencial no llega a un argumento, a un archivo, ni a otro destino"

# 1. The recorded argv carries a variable reference, and the key that IS in the
#    environment does not appear anywhere in it.
sandbox
run_install dev
check "el registro se emite con rc 0" "$RC" "0"
if grep -qF 'Authorization: Bearer ${DEVMATRIX_WORKSHOP_KEY_DEV}' "$RECORD"; then
  pass "el header grabado es una referencia a variable, sin expandir"
else
  fail "el header grabado es una referencia a variable, sin expandir" "$(tr '\n' '|' < "$RECORD")"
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

# 2. One variable per destination: prod does not read dev's.
for pair in "local:DEVMATRIX_WORKSHOP_KEY_LOCAL" "dev:DEVMATRIX_WORKSHOP_KEY_DEV" "prod:DEVMATRIX_WORKSHOP_KEY_PROD"; do
  dest="${pair%%:*}"; want="${pair##*:}"
  sandbox
  run_install "$dest"
  if grep -qF "Authorization: Bearer \${${want}}" "$RECORD"; then
    pass "$dest lee ${want}"
  else
    fail "$dest lee ${want}" "$(tr '\n' '|' < "$RECORD")"
  fi
  others=0
  for v in DEVMATRIX_WORKSHOP_KEY_LOCAL DEVMATRIX_WORKSHOP_KEY_DEV DEVMATRIX_WORKSHOP_KEY_PROD; do
    [ "$v" = "$want" ] && continue
    grep -qF "\${${v}}" "$RECORD" && others=$((others + 1))
  done
  check "$dest no lee la variable de ningún otro destino" "$others" "0"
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

# 9. Switching destination removes the previous registration first, so the old
#    destination's entry is never left behind next to the new one.
sandbox
MCP_LIST="DevMatrix: https://mcp-dev.devmatrix.dev/mcp"
run_install prod
unset MCP_LIST
if grep -qF 'remove' "$RECORD"; then pass "al cambiar de destino se remueve el registro anterior"; else fail "al cambiar de destino se remueve el registro anterior" "$(tr '\n' '|' < "$RECORD")"; fi
removed_before_added=1
awk '/^== mcp$/{n++} /^remove$/{if(r==0) r=n} /^add$/{if(a==0) a=n} END{exit !(r>0 && a>0 && r<a)}' "$RECORD" || removed_before_added=0
check "  y la remoción ocurre ANTES del alta" "$removed_before_added" "1"
teardown

echo
echo "  pass ${PASS}  ·  fail ${FAIL}"
[ "$FAIL" -eq 0 ]
