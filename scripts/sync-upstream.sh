#!/bin/bash
# Bring the files listed in UPSTREAM from a newer upstream commit. Nothing is merged: only those paths change.
# Usage: scripts/sync-upstream.sh <upstream commit or tag>   (after: git fetch upstream)
set -eu
cd "$(dirname "$0")/.."
commit=$(git rev-parse --short "$1^{commit}")
paths=$(grep -E '^(lib|test|android|third_party)/' UPSTREAM)
git checkout "$commit" -- $paths
sed -i 's#package:meshcore_open/#package:stafett/#' $(echo "$paths" | grep '^test/')
sed -i "s/^Commit:   .*/Commit:   $commit/" UPSTREAM
git add UPSTREAM $paths
echo "taken from upstream $commit; now run: flutter analyze && flutter test"
