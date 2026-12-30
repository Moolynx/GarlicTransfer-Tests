#!/bin/bash
# fresh.sh MINUTES PART...: wait until each part has shots newer than the last push, and a test result; then show the notes that matter
cd /home/claude/garlictransfer-ios; M=$1; shift; S=$(git log -1 --format=%ct tests/temp-ui-check 2>/dev/null || echo 0); END=$(( $(date +%s) + M*60 ))
while :; do n=0
  for p in "$@"; do git fetch -q tests +temp-ui-shots-$p:refs/shots/y$p 2>/dev/null; [ "$(git log -1 --format=%ct refs/shots/y$p 2>/dev/null || echo 0)" -gt "$S" ] || continue
    rm -rf /tmp/z$p; mkdir -p /tmp/z$p; git archive refs/shots/y$p | tar -x -C /tmp/z$p; grep -qE "' (passed|failed)" /tmp/z$p/notes.txt && n=$((n+1)); done
  [ $n = $# ] && break; [ $(date +%s) -ge $END ] && break; sleep 15; done
TZ=Australia/Melbourne date +%H:%M
for p in "$@"; do echo "== $p"; [ -f /tmp/z$p/notes.txt ] && grep -E "NOT|MISSING|NO |STILL|passed|failed|error|crash|temporary|HOT" /tmp/z$p/notes.txt | sed 's/-\[TouchCheck //' | cut -c1-230 | tail -${T:-25}; done
