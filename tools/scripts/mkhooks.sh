#!/bin/bash
# mkhooks.sh: writes uitest/hooks.patch again from two copies of the app, /tmp/hk/a (as it is) and /tmp/hk/b (with the hooks).
cd /tmp/hk && diff -ruN a b | sed '/^diff -ruN/d' > /home/claude/uitest/hooks.patch
