# Recipes for the maintainer. `just` lists them.

default:
    @just --list

# Sign the tag of a release and push it, which starts the release workflow: just release v0.1.0
release tag:
    ./scripts/release.sh {{tag}}
