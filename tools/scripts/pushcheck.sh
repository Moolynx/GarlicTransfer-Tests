#!/bin/bash
# pushcheck.sh PART...: put the test-only picture code on top of work and push it (parts: pad1 pad2 tall phone touch), or "clean" to delete the temporary branches.
set -euo pipefail
cd /home/claude/garlictransfer-ios
test -z "$(git status --porcelain)"
MSG="Temporary: picture each screen"; [ "$1" = clean ] && MSG="Temporary: clean"
git checkout -q -B temp-ui-check ${BASE:-main}
trap 'git checkout -q -f main; git clean -fdq App TouchCheck .github' EXIT
python3 -I /home/claude/scripts/uicheck.py
for f in App/*.swift App/Model/*.swift TouchCheck/*.swift; do /home/claude/swift/tc/usr/bin/swiftc -frontend -parse $f 2>&1 | grep error && exit 1 || true; done
rm -f TouchCheck/*.txt; printf '%s\n' ${TESTS1:-} > TouchCheck/touch1.txt; printf '%s\n' ${TESTS2:-} > TouchCheck/touch2.txt; printf '%s\n' ${TESTS3:-} > TouchCheck/touch3.txt; printf '%s\n' ${TESTS4:-} > TouchCheck/touch4.txt; printf '%s\n' ${TESTS5:-} > TouchCheck/touch5.txt
sed "s/PARTS/[$(echo "$@" | tr ' ' ',')]/" /home/claude/uitest/ui-check.yml > .github/workflows/ui-check.yml
rm -rf Scripts/__pycache__
git add -A && git -c core.hooksPath=/dev/null commit -qm "$MSG"
git push -q -f tests temp-ui-check
git rev-parse --short HEAD
