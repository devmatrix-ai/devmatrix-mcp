#!/usr/bin/env bash
# Every guard in this repository, in one command.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
rc=0
for t in install.test.sh manifests.test.sh; do
  ./"$t" || rc=1
  echo
done
[ "$rc" -eq 0 ] && echo "TODO VERDE" || echo "HAY ROJOS"
exit "$rc"
