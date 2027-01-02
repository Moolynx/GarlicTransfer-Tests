#!/bin/bash
# mkhooks.sh: writes uitest/hooks.patch again from two copies of the app, /tmp/hk/a (as it is) and /tmp/hk/b (with the hooks).
cd /tmp/hk && diff -ruN a b | sed '/^diff -ruN/d' > /tmp/hk/new.patch
# Two equal copies would wipe all hooks.
[ "$(grep -c '^+++' /tmp/hk/new.patch)" -ge 15 ] || { echo "Only a few files have hooks. Nothing was written."; exit 1; }
cp /tmp/hk/new.patch /home/claude/uitest/hooks.patch
