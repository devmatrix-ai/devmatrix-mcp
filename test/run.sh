#!/usr/bin/env bash
# Every guard in this repository, in one command.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
rc=0
# gateway.test.sh needs the local stack up and goes RED if it cannot reach
# it. That is deliberate: it is the only guard here that measures the thing
# that actually refuses an unauthenticated session, so it must never report
# green without having asked.
for t in install.test.sh manifests.test.sh headers.test.sh gateway.test.sh; do
  ./"$t" || rc=1
  echo
done
[ "$rc" -eq 0 ] && echo "TODO VERDE" || echo "HAY ROJOS"
exit "$rc"
