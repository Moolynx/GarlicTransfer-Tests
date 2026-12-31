#!/bin/bash
# tap.sh PART...: takes the project as it is in the folder, adds the hooks of the tap tests to a copy, and starts them in the test repository.
# TESTS1="testNew testNumbers" says what part touch1 runs, and so on up to touch5. The hooks are uitest/hooks.patch; the project itself is never changed.
set -euo pipefail
cd /home/claude/garlictransfer-ios; U=/home/claude/uitest; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
git ls-files -co --exclude-standard | tar c -T - 2>/dev/null | tar x -C "$D"
cd "$D"; patch -p1 -s --no-backup-if-mismatch < $U/hooks.patch
cp $U/UICheck.swift $U/UICheckSeed.swift $U/chain/Chain.swift App/; mkdir -p TouchCheck; cp $U/TouchCheck.swift $U/chain/server.py "$U/PPSA21704 Example Quest.js" TouchCheck/
for n in 1 2 3 4 5; do v=TESTS$n; printf '%s\n' ${!v:-} > TouchCheck/touch$n.txt; done
rm -f .github/workflows/*; sed "s/PARTS/[$(echo "$@" | tr ' ' ',')]/" $U/ui-check.yml > .github/workflows/ui-check.yml
for f in App/*.swift App/*/*.swift TouchCheck/*.swift; do /home/claude/swift/tc/usr/bin/swiftc -frontend -parse "$f" 2>&1 | grep error: && exit 1 || true; done
export GIT_DIR=/home/claude/garlictransfer-ios/.git GIT_WORK_TREE="$D" GIT_INDEX_FILE="$D.index"; rm -f "$GIT_INDEX_FILE"
git add -A .; C=$(git commit-tree "$(git write-tree)" -m "Temporary: picture each screen"); rm -f "$GIT_INDEX_FILE"
git push -q -f tests "$C:refs/heads/temp-ui-check" 2>&1 | grep -v "negotiation\|expected 'ack\|^remote" || true
git update-ref refs/remotes/tests/temp-ui-check "$C"; echo "${C:0:9}"
