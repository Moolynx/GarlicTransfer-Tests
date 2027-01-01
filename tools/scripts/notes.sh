#!/bin/bash
# notes.sh SINCE PART...: fetch what the parts have so far, and show their notes without waiting
cd /home/claude/garlictransfer-ios; S=$(date -d "$1 UTC" +%s); shift; date -u +%T
for p in "$@"; do ( git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; T=$(git log -1 --format=%ct refs/shots/x$p 2>/dev/null || echo 0); [ $T -gt $S ] || exit 0
mkdir -p /tmp/x$p; rm -f /tmp/x$p/*; git archive refs/shots/x$p | tar -x -C /tmp/x$p ) ; echo "== $p: $(ls /tmp/x$p 2>/dev/null | grep -c jpg) pictures"; grep -E "WRONG|NOT |MISSING|NO |STILL|BEHIND|error:|^== |Test Case|crash" /tmp/x$p/notes.txt 2>/dev/null | cut -c1-250; done
