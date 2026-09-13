#!/usr/bin/env bash
# Guards for mcp-headers, the script that hands the MCP client a credential.
#
# The subject is not "does it print a header". It is: can a key reach somewhere
# it must not -- a refusal message, a terminal, a destination it was not issued
# for -- and can a malformed setup produce a HALF-VALID answer instead of none.
#
# Leg 1 is the non-vacuity baseline and it runs first on purpose: if the happy
# path did not emit the key, every refusal below would pass for the wrong
# reason, because a script that always fails refuses everything correctly.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$ROOT/mcp-headers"
PASS=0
FAIL=0

fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; }
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "esperado: $3 / obtenido: $2"; fi; }

FIXTURE_KEY="dm_live_FIXTUREKEYNEVERINAMESSAGE"

# Every refusal message produced in this file lands here, so one leg at the end
# can sweep the lot for the key instead of trusting each leg to remember.
ALL_STDERR=""

sandbox() {
  SANDBOX="$(mktemp -d)"
  CREDS="$SANDBOX/creds"
  mkdir -p "$CREDS"
}
teardown() { [ -n "${SANDBOX:-}" ] && rm -rf "$SANDBOX"; }

# stdout and stderr are captured SEPARATELY: the whole point is that a refusal
# puts nothing on stdout, and merging the streams would hide exactly that.
run_helper() {
  OUT="$(DEVMATRIX_CREDENTIALS_DIR="$CREDS" HOME="$SANDBOX" bash "$HELPER" 2>"$SANDBOX/err")"
  RC=$?
  ERR="$(cat "$SANDBOX/err")"
  ALL_STDERR="${ALL_STDERR}
${ERR}"
  return 0
}

select_destination() { printf '%s\n' "$1" > "$CREDS/destination"; }
write_key() {
  printf '%s\n' "$2" > "$CREDS/$1.env"
  chmod 600 "$CREDS/$1.env"
}

echo "mcp-headers — la clave sale sólo por stdout, sólo para su destino, o no sale"

# ---------------------------------------------------------------- 1. baseline
sandbox
select_destination dev
write_key dev "DEVMATRIX_WORKSHOP_KEY_DEV=$FIXTURE_KEY"
run_helper
check "camino feliz: rc 0" "$RC" "0"
check "emite exactamente el objeto de headers con la clave" \
  "$OUT" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
check "el camino feliz no escribe nada en stderr" "$ERR" ""
teardown

# --------------------------------------------------- 2. no destination chosen
sandbox
run_helper
check "sin archivo de destino: rc 2" "$RC" "2"
check "  y stdout vacío" "$OUT" ""
if printf '%s' "$ERR" | grep -qF "destination"; then
  pass "  y el mensaje nombra el archivo que falta"
else
  fail "  y el mensaje nombra el archivo que falta" "stderr: $ERR"
fi
teardown

# ------------------------------------------- 3. destination outside the set
sandbox
select_destination staging
run_helper
check "destino fuera del conjunto cerrado: rc 3" "$RC" "3"
check "  y stdout vacío" "$OUT" ""
if printf '%s' "$ERR" | grep -qF "local dev prod"; then
  pass "  y el mensaje enumera el conjunto cerrado"
else
  fail "  y el mensaje enumera el conjunto cerrado" "stderr: $ERR"
fi
teardown

# ------------------------------ 4. a key pasted into the destination file
# The most likely way a secret ends up in the wrong place is a human pasting it
# where a word goes. The refusal must describe it, never echo it.
sandbox
select_destination "$FIXTURE_KEY"
run_helper
check "una clave pegada como destino: rc 3" "$RC" "3"
if printf '%s' "$ERR" | grep -qF "$FIXTURE_KEY"; then
  fail "  y la clave NO aparece en el rechazo" "stderr: $ERR"
else
  pass "  y la clave NO aparece en el rechazo"
fi
teardown

# --------------------------------------------------------- 5. key file absent
sandbox
select_destination dev
run_helper
check "sin archivo de clave: rc 4" "$RC" "4"
if printf '%s' "$ERR" | grep -qF "DEVMATRIX_WORKSHOP_KEY_DEV"; then
  pass "  y el mensaje nombra la variable exacta que falta"
else
  fail "  y el mensaje nombra la variable exacta que falta" "stderr: $ERR"
fi
teardown

# ---------------------------------------------------- 6. key file world-readable
sandbox
select_destination dev
write_key dev "DEVMATRIX_WORKSHOP_KEY_DEV=$FIXTURE_KEY"
chmod 644 "$CREDS/dev.env"
run_helper
check "archivo de clave legible por otros: rc 5" "$RC" "5"
check "  y la clave NO se emite igual" "$OUT" ""
if printf '%s' "$ERR" | grep -qF "chmod 600"; then
  pass "  y el mensaje trae el comando exacto de arreglo"
else
  fail "  y el mensaje trae el comando exacto de arreglo" "stderr: $ERR"
fi
teardown

# ------------------------------------- 7. the cross-destination boundary
# A prod key sitting in dev.env is not read. This is the boundary that the
# whole design exists for, and it holds structurally: the variable name is
# derived from the selected destination.
sandbox
select_destination dev
write_key dev "DEVMATRIX_WORKSHOP_KEY_PROD=$FIXTURE_KEY"
run_helper
check "clave de OTRO destino en el archivo: rc 6" "$RC" "6"
check "  y no se emite la clave ajena" "$OUT" ""
teardown

# ----------------------------- 8. selecting prod does not reach the dev key
sandbox
select_destination prod
write_key dev "DEVMATRIX_WORKSHOP_KEY_DEV=$FIXTURE_KEY"
run_helper
check "elegir prod con sólo una clave de dev: rc 4" "$RC" "4"
check "  y la clave de dev no viaja a prod" "$OUT" ""
teardown

# ------------------------------------------ 9. a value that is not key-shaped
sandbox
select_destination dev
write_key dev "DEVMATRIX_WORKSHOP_KEY_DEV=con espacio adentro"
run_helper
check "valor con caracteres que una clave no usa: rc 7" "$RC" "7"
check "  y stdout vacío, no un JSON roto" "$OUT" ""
teardown

# ------------------------------------- 10. the env file is READ, never sourced
# `.` on this file would execute whatever is in it. The canary proves it does
# not: if the line ran, the file would exist.
sandbox
select_destination dev
CANARY="$SANDBOX/the-file-was-sourced"
{
  printf 'touch %s\n' "$CANARY"
  printf 'DEVMATRIX_WORKSHOP_KEY_DEV=%s\n' "$FIXTURE_KEY"
} > "$CREDS/dev.env"
chmod 600 "$CREDS/dev.env"
run_helper
if [ -e "$CANARY" ]; then
  fail "el archivo de claves se LEE, no se ejecuta" "el canario existe: se hizo source"
else
  pass "el archivo de claves se LEE, no se ejecuta"
fi
check "  y la clave se resuelve igual" "$OUT" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
teardown

# ------------------------------------------- 11. tolerated spellings of a value
sandbox
select_destination dev
write_key dev "export DEVMATRIX_WORKSHOP_KEY_DEV=\"$FIXTURE_KEY\""
run_helper
check "acepta la forma export con comillas" \
  "$OUT" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
teardown

sandbox
printf 'dev  \r\n' > "$CREDS/destination"
write_key dev "DEVMATRIX_WORKSHOP_KEY_DEV=$FIXTURE_KEY"
run_helper
check "tolera espacios y CRLF en el archivo de destino" \
  "$OUT" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
teardown

# ------------------------------------------------------- 12. local, end to end
sandbox
select_destination local
write_key local "DEVMATRIX_WORKSHOP_KEY_LOCAL=$FIXTURE_KEY"
run_helper
check "local resuelve su propio archivo y su propia variable" \
  "$OUT" "{\"Authorization\":\"Bearer $FIXTURE_KEY\"}"
teardown

# ------------------------------------- 13. the sweep over every refusal above
if printf '%s' "$ALL_STDERR" | grep -qF "$FIXTURE_KEY"; then
  fail "NINGÚN mensaje de esta corrida contiene la clave" \
    "apareció en stderr de alguna pata"
else
  pass "NINGÚN mensaje de esta corrida contiene la clave"
fi

# 14. Every refusal says out loud that it does not close anything, because the
#     measurement says the client ignores it. A message that implies otherwise
#     would be the false comfort this whole design is trying not to ship.
sandbox
run_helper
if printf '%s' "$ERR" | grep -qF "connects without a key"; then
  pass "el rechazo declara que el cliente conecta igual (medido 2026-09-14)"
else
  fail "el rechazo declara que el cliente conecta igual" "stderr: $ERR"
fi
teardown

echo
echo "  ${PASS} pasaron / ${FAIL} fallaron"
[ "$FAIL" -eq 0 ]
