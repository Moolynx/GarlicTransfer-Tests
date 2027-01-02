#!/bin/bash
# fetchshots.sh PART...: gets the pictures and notes that are there by now, and shows what is not ok
cd /home/claude/garlictransfer-ios; S=$(date -d "$(cat /tmp/tapstart) UTC" +%s)
for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; [ $(git log -1 --format=%ct refs/shots/x$p 2>/dev/null || echo 0) -gt $S ] || { echo "== $p: nothing yet"; continue; }
 rm -rf /tmp/x$p; mkdir -p /tmp/x$p; git archive refs/shots/x$p | tar -x -C /tmp/x$p; echo "== $p: $(ls /tmp/x$p | wc -l) files, $(grep -c ' ok \|found' /tmp/x$p/notes.txt) ok"; done
