#!/bin/sh
# Copies the documentation of a release of Girdra into the site, so that the docs have a single source.
#   scripts/sync-docs.sh [REF]      a tag such as v0.5.0; by default the one written in the file docs-ref
#   scripts/sync-docs.sh --latest   the latest release; it is written in docs-ref, to commit in a pull request
# The files land in src/content/docs/docs and public/docs, which Git ignores. GIRDRA_DOCS_REPOSITORY and
# GIRDRA_DOCS_API / GIRDRA_DOCS_TARBALL change where they are read from, for a fork or a test.
set -eu

cd "$(dirname -- "$0")/.."

repository=${GIRDRA_DOCS_REPOSITORY:-Girdra/girdra}
api=${GIRDRA_DOCS_API:-https://api.github.com/repos/$repository}
codeload=${GIRDRA_DOCS_TARBALL:-https://codeload.github.com/$repository/tar.gz/refs/tags}

ref=${1:-}
latest=
if [ "$ref" = --latest ]; then
        latest=1
        ref=$(curl -fsS --proto '=https,http' "$api/releases/latest" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)
elif [ -z "$ref" ]; then
        ref=$(cat docs-ref 2>/dev/null || true)
fi
printf '%s' "$ref" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$' || {
        echo "Cannot read a release tag: '$ref'." >&2
        exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsS --proto '=https,http' -o "$work/release.tar.gz" "$codeload/$ref"
mkdir "$work/release"
tar -xzf "$work/release.tar.gz" -C "$work/release" --strip-components=1
[ -d "$work/release/docs" ] || {
        echo "The release $ref has no docs folder." >&2
        exit 1
}

pages=src/content/docs/docs
rm -rf "$pages" public/docs
mkdir -p "$pages" public/docs/images
cp "$work"/release/docs/images/* public/docs/images/

blob="https://github.com/$repository/blob/$ref"
for file in "$work"/release/docs/*.md; do
        name=$(basename "$file" .md)
        title=$(sed -n 's/^# //p' "$file" | head -n 1)
        [ -n "$title" ] || title=$name
        {
                printf -- '---\ntitle: "%s"\n---\n' "$(printf '%s' "$title" | sed 's/"/\\"/g')"
                # Drop the first heading (the page title), then point the links at the site or at GitHub.
                awk 'BEGIN{done=0} !done && /^# /{done=1; next} {print}' "$file" |
                        sed -E -e "s|\]\(\.\./|](${blob}/|g" \
                                -e 's|\]\(images/|](/docs/images/|g' \
                                -e 's|\]\(([a-z-]+)\.md(#[^)]*)?\)|](/docs/\1/\2)|g'
        } >"$pages/$name.md"
done
printf '%s\n' "$ref" >"$pages/.ref"
[ -z "$latest" ] || printf '%s\n' "$ref" >docs-ref
echo "Documentation of $ref copied: $(ls "$pages" | wc -l | tr -d ' ') files."
