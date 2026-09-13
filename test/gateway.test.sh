#!/usr/bin/env bash
# Guard for the ONLY thing in this design that actually closes.
#
# Measured 2026-09-14 against claude-code 2.1.2 with a local recording server:
# when the headers helper exits non-zero, prints something that is not JSON, or
# is skipped entirely because the workspace has no persisted trust, the client
# CONNECTS TO THE DESTINATION ANYWAY with no Authorization header. It does not
# abort and it does not retry. Four different failures, one destination.
#
# So `mcp-headers` refusing is hygiene, not enforcement. What stops an
# unauthenticated session is the gateway answering 401. A guard that only
# proved the helper refuses would be proving a refusal nobody obeys -- green
# meaning "the check did not look".
#
# This file looks. If it cannot reach the gateway it goes RED, because the
# alternative is reporting that anonymous access is refused without having
# asked. There is no denominator here to shrink: one subject, or nothing.
set -uo pipefail

URL="${DEVMATRIX_GATEWAY_URL:-http://localhost:8090/mcp}"
PASS=0
FAIL=0

fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; }
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }

echo "gateway — un intento anónimo es rechazado, y se distingue de un gateway roto"
echo "  destino: ${URL}"

# Nothing of DevMatrix leaves this machine because of a test run. A remote
# target has to be asked for, out loud, one variable at a time.
case "$URL" in
  http://localhost:*|http://127.0.0.1:*|http://\[::1\]:*) : ;;
  *)
    if [ "${DEVMATRIX_GATEWAY_ALLOW_REMOTE:-}" != "1" ]; then
      fail "el guard apunta fuera de loopback sin permiso explícito" \
        "poné DEVMATRIX_GATEWAY_ALLOW_REMOTE=1 si de verdad querés medir ${URL}"
      echo; echo "  ${PASS} pasaron / ${FAIL} fallaron"; exit 1
    fi ;;
esac

BODY="$(mktemp)"
probe() {
  # $1 = extra curl args (may be empty). Prints the status code; body in $BODY.
  curl -s -o "$BODY" -w '%{http_code}' --max-time 10 -X POST "$URL" \
    -H 'content-type: application/json' \
    -H 'accept: application/json, text/event-stream' \
    "$@" \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' 2>/dev/null
}

# ------------------------------------------------- reachability, stated loudly
CODE="$(probe -H 'X-Guard: reachability')"
if [ -z "$CODE" ] || [ "$CODE" = "000" ]; then
  fail "el gateway responde" \
    "no se pudo alcanzar ${URL}: este guard NO puede reportar verde sin medir. Levantá el stack local."
  rm -f "$BODY"
  echo; echo "  ${PASS} pasaron / ${FAIL} fallaron"
  exit 1
fi
pass "el gateway responde (HTTP ${CODE} a una request cualquiera)"

# --------------------------------------------------------- 1. anonymous is 401
CODE="$(probe)"
if [ "$CODE" = "401" ]; then
  pass "sin Authorization: HTTP 401"
else
  fail "sin Authorization: HTTP 401" "obtenido: ${CODE}"
fi

ANON_BODY="$(cat "$BODY")"
if printf '%s' "$ANON_BODY" | grep -qiF "missing Authorization"; then
  pass "  y el motivo nombra el header ausente"
else
  fail "  y el motivo nombra el header ausente" "cuerpo: ${ANON_BODY}"
fi

# ------------------------------------------- 2. the discriminator, not a repeat
# A gateway that answered 401 to everything -- misconfigured, or with its key
# store down -- would pass leg 1 while refusing legitimate keys too. That is a
# broken gateway, not an enforcing one, and green would mean the wrong thing.
# The two refusals are only distinguishable by their REASON, so that is what is
# asserted.
CODE="$(probe -H 'Authorization: Bearer not-a-real-key-just-a-probe')"
BOGUS_BODY="$(cat "$BODY")"
if [ "$CODE" = "401" ]; then
  pass "con un bearer inválido: HTTP 401"
else
  fail "con un bearer inválido: HTTP 401" "obtenido: ${CODE}"
fi
if printf '%s' "$BOGUS_BODY" | grep -qiF "invalid or revoked"; then
  pass "  y su motivo es OTRO: el gateway distingue ausente de inválido"
else
  fail "  y su motivo es OTRO: el gateway distingue ausente de inválido" \
    "cuerpo: ${BOGUS_BODY}"
fi
if [ "$ANON_BODY" != "$BOGUS_BODY" ]; then
  pass "  los dos rechazos no son el mismo cuerpo"
else
  fail "  los dos rechazos no son el mismo cuerpo" \
    "un 401 uniforme no prueba enforcement: cuerpo: ${ANON_BODY}"
fi

# ------------------------------ 3. the exact shape the failed helper produces
# When `mcp-headers` refuses it emits nothing, and the client sends no header
# at all. An empty header value is the adjacent shape, and it must not be a way
# past the door.
CODE="$(probe -H 'Authorization;')"
if [ "$CODE" = "401" ]; then
  pass "con Authorization presente pero vacío: HTTP 401"
else
  fail "con Authorization presente pero vacío: HTTP 401" "obtenido: ${CODE}"
fi

rm -f "$BODY"
echo
echo "  ${PASS} pasaron / ${FAIL} fallaron"
[ "$FAIL" -eq 0 ]
