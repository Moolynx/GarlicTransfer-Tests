#!/bin/bash
# w11.sh MINUTES PATTERN PARTS...: wait until the notes of the parts match, then show them
cd /home/claude/garlictransfer-ios; M=$1; PAT=$2; shift 2; END=$(( $(date +%s) + M*60 ))
while [ $(date +%s) -lt $END ]; do n=0; for p in $@; do git fetch -q tests +temp-ui-shots-touch$p:refs/shots/ytouch$p 2>/dev/null; [ $(git log -1 --format=%ct refs/shots/ytouch$p) -gt $(cat /tmp/w11.since) ] && git show refs/shots/ytouch$p:notes.txt 2>/dev/null | grep -qE "$PAT" && n=$((n+1)); done; [ $n -eq $# ] && break; sleep 20; done
date +%H:%M; for p in $@; do rm -rf /tmp/z11-$p; mkdir -p /tmp/z11-$p; git archive refs/shots/ytouch$p | tar -x -C /tmp/z11-$p; echo "== $p $(git log -1 --format=%cd --date=format:%H:%M refs/shots/ytouch$p)"; grep -E "\] (ok|NOT|WRONG|LEFT|NO |MISSING|STILL|tapped|answered|heard|SENT)|passed|failed|error|PS5 (log|window|WRONG)" /tmp/z11-$p/notes.txt | sed 's/-\[TouchCheck //' | grep -v "objc" | tail -${T:-30} | cut -c1-150; done
