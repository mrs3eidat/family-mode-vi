#!/bin/sh
# Joins the fake game, the script and the checks into one file any Luau can run.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
{ cat tests/fake_vise.luau; echo "local function load_mod()"; cat scripts/family_mode.luau; echo "end"; cat tests/checks.luau; } > build/all.luau
