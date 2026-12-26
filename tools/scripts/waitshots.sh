#!/bin/bash
# waitshots.sh SINCE PARTS... : wait until one of the parts has new pictures
cd /home/claude/garlictransfer-ios; S=$(date -d "$1 UTC" +%s); shift
for i in $(seq 1 56); do d=""; for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; [ $(git log -1 --format=%ct refs/shots/x$p 2>/dev/null || echo 0) -gt $S ] && d="$d $p"; done; [ -n "$d" ] && break; sleep 9; done
date -u +%H:%M; echo "arrived:$d"
for p in $d; do mkdir -p /tmp/x$p; git archive refs/shots/x$p | tar -x -C /tmp/x$p; echo "== $p: $(ls /tmp/x$p | tr '\n' ' ')"; grep -vE "in GarlicTransfer|WAIT|^HOT" /tmp/x$p/notes.txt 2>/dev/null | cut -c1-260 | tail -70; done
