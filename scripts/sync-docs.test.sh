#!/bin/sh
# Tests scripts/sync-docs.sh with a fake curl that serves a small release: no network.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin" "$work/src/girdra-1/docs/images"
printf '# Install\n\nSee [Swarm](swarm.md#stack), [changelog](../CHANGELOG.md) and ![shot](images/a.webp).\n' >"$work/src/girdra-1/docs/install.md"
printf '# Swarm "stack"\n\nBack to [install](install.md).\n' >"$work/src/girdra-1/docs/swarm.md"
printf 'image' >"$work/src/girdra-1/docs/images/a.webp"
tar -czf "$work/release.tar.gz" -C "$work/src" girdra-1

cat >"$work/bin/curl" <<'CURL'
#!/bin/sh
out=
while [ "$#" -gt 1 ]; do
        case "$1" in -o) out=$2; shift ;; esac
        shift
done
case "$1" in
*/releases/latest) printf '{"tag_name": "v1.2.3"}\n' ;;
*/refs/tags/v1.2.3) cp "$FAKE_TARBALL" "$out" ;;
*) echo "unexpected $1" >&2; exit 22 ;;
esac
CURL
chmod +x "$work/bin/curl"

# Work on a copy, so that the real site is left alone.
mkdir "$work/site"
cp -R "$root/scripts" "$work/site/scripts"
export PATH="$work/bin:$PATH" FAKE_TARBALL="$work/release.tar.gz"

failures=0
expect() {
        name=$1
        shift
        if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

(cd "$work/site" && ./scripts/sync-docs.sh --latest) >"$work/out" 2>&1 || cat "$work/out"
expect 'the latest release is written in docs-ref' grep -qx 'v1.2.3' "$work/site/docs-ref"
rm -rf "$work/site/src"
(cd "$work/site" && ./scripts/sync-docs.sh) >"$work/out" 2>&1 || cat "$work/out"
pages=$work/site/src/content/docs/docs
expect 'the latest release is read' grep -qx 'v1.2.3' "$pages/.ref"
expect 'the page title becomes the front matter' grep -q '^title: "Install"' "$pages/install.md"
expect 'the first heading is dropped' sh -c "! grep -q '^# ' '$pages/install.md'"
expect 'a quote in a title is escaped' grep -q '^title: "Swarm \\"stack\\""' "$pages/swarm.md"
expect 'a link to a page keeps its anchor' grep -q '(/docs/swarm/#stack)' "$pages/install.md"
expect 'a link to a page without anchor' grep -q '(/docs/install/)' "$pages/swarm.md"
expect 'a link outside the docs goes to GitHub' grep -q '(https://github.com/Girdra/girdra/blob/v1.2.3/CHANGELOG.md)' "$pages/install.md"
expect 'an image goes to the site' grep -q '(/docs/images/a.webp)' "$pages/install.md"
expect 'the images are copied' test -f "$work/site/public/docs/images/a.webp"

expect 'a bad tag is refused' sh -c "cd '$work/site' && ! ./scripts/sync-docs.sh main >/dev/null 2>&1"

if [ "$failures" -gt 0 ]; then
        echo "$failures check(s) failed." >&2
        exit 1
fi
echo 'All sync-docs tests passed.'
