#!/bin/bash
# until.sh UNTIL PART=TEST...: wait until each part has the result of its test, then show its notes
cd /home/claude/garlictransfer-ios; U=$1; shift
while :; do n=0
  for x in "$@"; do p=${x%%=*}; t=${x##*=}; git fetch -q tests +temp-ui-shots-$p:refs/shots/y$p 2>/dev/null; mkdir -p /tmp/y$p; git archive refs/shots/y$p | tar -x -C /tmp/y$p; grep -q "TouchCheck $t\]' \(passed\|failed\)" /tmp/y$p/notes.txt && n=$((n+1)); done
  [ $n = $# ] && break; [ "$(date -u +%H%M)" -ge "$U" ] && break; sleep 20
done
date -u +%H:%M; for x in "$@"; do p=${x%%=*}; t=${x##*=}; echo "== $p $t"; grep -E "$t|^PS5" /tmp/y$p/notes.txt | sed 's/-\[TouchCheck //' | cut -c1-180 | tail -${T:-40}; done
