#!/bin/bash
# bad.sh UNTIL PARTS...: wait, then show finished tests and everything that did not go as expected
U=$1; shift; cd /home/claude/garlictransfer-ios
while [ "$(date -u +%H%M)" -lt "$U" ]; do bash /home/claude/scripts/see.sh | grep -v clean | grep -q "in_progress\|queued" || break; sleep 25; done
for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; mkdir -p /tmp/x$p; git archive refs/shots/x$p | tar -x -C /tmp/x$p; done
date -u +%H:%M; for p in "$@"; do echo "== $p: $(grep "^Test Case.*\(passed\|failed\)" /tmp/x$p/notes.txt | sed "s/.*TouchCheck \(test[A-Za-z0-9]*\).* \(passed\|failed\).*/\1 \2/" | sort -u | tr '\n' ',')"; grep -E "NOT |MISSING|WRONG|STILL THERE|SHOULD NOT|NO |CANNOT|MOVED|SENT AGAIN|KEYBOARD CAME" /tmp/x$p/notes.txt | grep -v "^HOT\|in GarlicTransfer" | sed 's/-\[TouchCheck //' | cut -c1-170 | sort | uniq -c; done
