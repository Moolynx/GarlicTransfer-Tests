#!/bin/bash
# poll.sh UNTIL(HHMM utc) PATTERN PARTS...: fetch notes until the pattern is in one of them
cd /home/claude/garlictransfer-ios; U=$1; P=$2; shift 2
while :; do
  for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; mkdir -p /tmp/x$p; git archive refs/shots/x$p | tar -x -C /tmp/x$p; done
  n=0; for p in "$@"; do grep -qE "$P" /tmp/x$p/notes.txt && n=$((n+1)); done
  [ $n = $# ] && break; [ "$(date -u +%H%M)" -ge "$U" ] && break; sleep 20
done
date -u +%H:%M; for p in "$@"; do echo "== $p"; grep -vE "^HOT|WAIT|in GarlicTransfer" /tmp/x$p/notes.txt | sed 's/-\[TouchCheck //' | cut -c1-210 | tail -${T:-60}; done
