#!/bin/sh
# The checks of the CI, in one script. Run it before every push.
#   scripts/quality.sh            all the checks
#   scripts/quality.sh site       only the named checks: repository, scripts, site, container
set -eu

cd "$(dirname -- "$0")/.."

repository() { ./scripts/check-private-references.sh; }

scripts() {
  ./scripts/sync-docs.test.sh
  ./scripts/update.test.sh
  ./scripts/install.test.sh
}

site() {
  pnpm install --frozen-lockfile
  ./scripts/sync-docs.sh
  pnpm build
  pnpm check
  pnpm test
}

container() { ./scripts/test-container.sh; }

if [ "$#" -eq 0 ]; then set -- repository scripts site container; fi
for check in "$@"; do
  case "$check" in
    repository | scripts | site | container) "$check" || { echo "== $check failed ==" >&2; exit 1; } ;;
    *) echo "Unknown check: $check" >&2; exit 2 ;;
  esac
done
echo 'All checks passed.'
