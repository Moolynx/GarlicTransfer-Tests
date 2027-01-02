#!/bin/bash
# compiled.sh: waits until the last push to the Tests repo is compiled, and shows the errors
ID=$(gh api 'repos/Moolynx/GarlicTransfer-Tests/actions/runs?per_page=1' -q '.workflow_runs[0].id')
for i in $(seq 1 26); do D=$(gh api "repos/Moolynx/GarlicTransfer-Tests/actions/runs/$ID/jobs?per_page=50" -q '.jobs[]|.id as $j|.steps[]|select(.name=="Compile for the simulator" and .status=="completed")|"\($j) \(.conclusion)"' | grep "success\|failure" | head -1); [ -n "$D" ] && break; sleep 20; done
echo "$ID $D"; case "$D" in *failure) sleep 5; gh api repos/Moolynx/GarlicTransfer-Tests/actions/jobs/${D% *}/logs | grep -E " error: " | cut -c30-330 | sort -u | head;; esac
