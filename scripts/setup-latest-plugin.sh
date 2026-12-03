#!/bin/bash
# Cloud environment setup script: install the newest released factory plugin.
# Unlike the pinned script, it ignores the tag in .claude/settings.json and
# resolves the highest vX.Y.Z tag of Henry-cmd325/my-factory at setup time.
# It removes any installed copy first, so a cached older version never survives.
repo=Henry-cmd325/my-factory
ref=$(git ls-remote --tags --refs "https://github.com/$repo" 'v*' \
  | sed 's|.*refs/tags/||' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -V | tail -n 1)
if [ -z "$ref" ]; then
  echo "setup-latest-plugin: could not resolve the latest tag of $repo" >&2
  exit 0
fi
echo "setup-latest-plugin: installing factory@my-factory $ref"
claude plugin uninstall factory@my-factory --scope user >/dev/null 2>&1 || true
claude plugin marketplace remove my-factory >/dev/null 2>&1 || true
claude plugin marketplace add "$repo@$ref" || true
claude plugin install factory@my-factory --scope user || true
claude plugin list 2>/dev/null | grep -A1 'factory@my-factory' || true
