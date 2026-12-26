#!/bin/bash
# t.sh [filter]: sync, test, show only what matters
bash /home/claude/swift/core/sync.sh; cd /home/claude/swift/core
PATH=/home/claude/swift/tc/usr/bin:$PATH timeout ${T:-590} swift test ${1:+--filter $1} > /tmp/t.log 2>&1
grep -E "error:|XCTAssert|Fatal|failed \\(" /tmp/t.log | sort -u | cut -c1-300 | head -${2:-50}; grep Executed /tmp/t.log | sort -t" " -k2 -n | awk "{print \$2,\$3,\$5,\$6}" | sort -n | tail -1
