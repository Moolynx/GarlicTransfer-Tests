#!/bin/bash
# now.sh SINCE PART...: fetches what is there since a time (UTC) and shows the notes of each part, without waiting
cd /home/claude/garlictransfer-ios; S=$(date -d "$1 UTC" +%s); shift
for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/x$p 2>/dev/null; T=$(git log -1 --format=%ct refs/shots/x$p 2>/dev/null || echo 0)
  [ "$T" -gt "$S" ] || { echo "== $p: nothing yet"; continue; }
  rm -rf /tmp/x$p; mkdir -p /tmp/x$p; git archive refs/shots/x$p | tar -x -C /tmp/x$p
  echo "== $p $(date -u -d @$T +%H:%M): $(ls /tmp/x$p | grep -c jpg) pictures"; grep -vE "in GarlicTransfer|WAIT|^HOT|^LOAD|log Work|log Cloud" /tmp/x$p/notes.txt | sed 's/-\[TouchCheck //; s/Test Suite.*//' | cut -c1-200 | tail -${N:-60}; done
