#!/bin/bash
# try.sh: compile what is in the folder right now on a Mac, in the test repository. The project itself gets no commit.
cd /home/claude/garlictransfer-ios
P=/home/claude/swift/tc/usr/bin/swiftc; bad=0
for f in App/*.swift App/Model/*.swift; do $P -frontend -parse $f 2>&1 | grep error: && bad=1; done; [ $bad = 1 ] && exit 1
export GIT_INDEX_FILE=/tmp/try.index; cp .git/index $GIT_INDEX_FILE; git add -A
B=$(git hash-object -w /home/claude/uitest/compile.yml)
git ls-files .github | xargs git update-index --force-remove; git update-index --add --cacheinfo 100644,$B,.github/workflows/compile.yml
C=$(git commit-tree $(git write-tree) -m "Compile"); unset GIT_INDEX_FILE
git push -q -f tests $C:refs/heads/compile 2>&1 | grep -v "^remote\|negotiation"
R=repos/Moolynx/GarlicTransfer-Tests
for i in $(seq 1 20); do sleep 3; RUN=$(gh api "$R/actions/runs?head_sha=$C" --jq '.workflow_runs[0].id' 2>/dev/null); [ -n "$RUN" ] && break; done
echo "run $RUN"
# The first Mac that is done counts. The other one is stopped.
for i in $(seq 1 55); do
  J=$(gh api $R/actions/runs/$RUN/jobs --jq '[.jobs[]|select(.status=="completed" and .conclusion!="cancelled")][0]|select(.)|.id' 2>/dev/null); [ -n "$J" ] && break; sleep 8
done
gh api $R/actions/runs/$RUN/jobs --jq '.jobs[]|[.name,.status,(.conclusion//"")]|@tsv'; gh api -X POST $R/actions/runs/$RUN/cancel >/dev/null 2>&1
echo "after $((i*8)) s"
gh api $R/actions/jobs/$J/logs 2>/dev/null | grep -E "error:|warning: |BUILD " | sed 's/^[^ ]* //; s#/Users/runner/work/[^/]*/[^/]*/##' | sort -u > /tmp/quick.log
grep -v "warning: " /tmp/quick.log | cut -c1-280 | head -${1:-70}; echo "warnings: $(grep -c 'warning: ' /tmp/quick.log)"
