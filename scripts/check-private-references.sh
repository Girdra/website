#!/bin/sh
# Refuses obvious secrets and machine-specific paths in the files Git would publish.
# Keep your own words (name, e-mail, domain...) one per line in .private-words:
# the file is ignored by Git and checked too.
set -eu

cd "$(dirname -- "$0")/.."

patterns=$(mktemp)
trap 'rm -f "$patterns"' EXIT
cat >"$patterns" <<'EOF'
-----BEGIN [A-Z ]*PRIVATE KEY-----[^"\\.]*$
ghp_[A-Za-z0-9]{36}
github_pat_[A-Za-z0-9_]{60,}
AKIA[0-9A-Z]{16}
GOCSPX-[A-Za-z0-9_-]{20,}
/Users/[a-z]+/
/home/(pi|[a-z]+)/
EOF
[ ! -f .private-words ] || grep -v '^[[:space:]]*$' .private-words >>"$patterns" || true

if git grep --untracked -nIiEf "$patterns" -- ':!scripts/check-private-references.sh' ':!LICENSE' ':!pnpm-lock.yaml'; then
  echo 'Secret or private reference found in the files above.' >&2
  exit 1
fi
