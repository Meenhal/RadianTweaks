#!/bin/zsh
# Tries every tweak in a separate copy of Radian. Run by make test.
set -uo pipefail
cd "${0:A:h}"
scripts/test-copy || exit 1
source scripts/test-env
export RADIANTWEAKS_TEST=$test/report.json
cp build/Inspect.dylib $RADIANPATCH_HOME/.new && mv -f $RADIANPATCH_HOME/.new $RADIANPATCH_HOME/RadianTweaks.dylib
rm -f $RADIANTWEAKS_TEST $RADIANPATCH_HOME/safe-mode.plist
rm -rf $RADIANPATCH_HOME/cli/RadianControl.sock $RADIANPATCH_HOME/cli/Chromium  # left by a copy that was closed
$RADIANPATCH_APP/Contents/MacOS/Radian --isolated-profile >$test/test.log 2>&1 & pid=$!
trap 'close_copy $pid; exit 1' INT TERM
for _ in {1..240}; do [[ -s $RADIANTWEAKS_TEST ]] && break; kill -0 $pid 2>/dev/null || break; sleep 0.25; done
close_copy $pid
[[ -s $RADIANTWEAKS_TEST ]] || { echo "✗ Radian closed, or didn't finish in a minute"; tail -5 $test/test.log; exit 1; }
python3 - $RADIANTWEAKS_TEST <<'P'
import json, sys
report = json.load(open(sys.argv[1]))
for key in report["unseen"]: print(f"? {key}: Radian showed nothing for it to hide, so this didn't test it")
for problem in report["problems"]: print(f"✗ {problem}")
if not report["problems"]: print(f"✓ {report['tweaks']} tweaks in {report['scenarios']} combinations, on Radian {report['radian']}")
sys.exit(bool(report["problems"]))
P
