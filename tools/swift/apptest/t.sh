#!/bin/bash
R=/home/claude/garlictransfer-ios; bash /home/claude/swift/core/sync.sh; cd /home/claude/swift/apptest; mkdir -p gone; mv -f Tests/AppTests/ConsoleUploadContext.swift Tests/AppTests/UploadLibrary.swift gone/ 2>/dev/null
cp $R/App/{PS5Transfers,PS5List,UploadPackage}.swift $R/Tests/GarlicCoreTests/FakePS5.swift Tests/AppTests/
sed -i -E 's/\[\.protectionKey: ?FileProtectionType\.[A-Za-z]+\]/[:]/g' Tests/AppTests/*.swift
PATH=/home/claude/swift/tc/usr/bin:$PATH timeout 590 swift test ${1:+--filter $1} > /tmp/at.log 2>&1
grep -E "error:|XCTAssert|Fatal|Executed" /tmp/at.log | sort -u | cut -c1-300 | head -40
