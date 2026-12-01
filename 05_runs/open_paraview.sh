#!/bin/zsh
# Open one of our ParaView views on the Mac, with no manual step.
#   05_runs/open_paraview.sh                  -> paraview_milestone.py, milestone 0.100
#   05_runs/open_paraview.sh milestone 0.200  -> paraview_milestone.py, milestone 0.200
#   05_runs/open_paraview.sh strip            -> paraview_strip.py (prop1 + cycle 1, lab 0 - 0.8 m)
# Why: ParaView 6.2.1 on this Mac loads the data at startup but does not redraw its window until the window is
# resized (it stays grey with an empty Pipeline Browser). This script waits until the data is loaded and then
# changes the window size by 1 pixel and back, which makes it draw.
# Needs once: System Settings > Privacy & Security > Accessibility > switch on the app you run this from
# (Terminal or Visual Studio Code). Without it the window opens but you have to resize it yourself.
set -u
VIEW=${1:-milestone}
MS=${2:-0.100}
REPO=$HOME/Documents/Research/repos/ozone_detonation
PY=$REPO/05_runs/paraview_$VIEW.py
[ -f "$PY" ] || { echo "no such view: $PY"; exit 1; }
APP=/Applications/ParaView-6.2.1.app

before=$(pgrep -f "$APP/Contents/MacOS/paraview" | tr '\n' ' ')
open -n -a "$APP" --env MILESTONE="$MS" --args --script="$PY"
pid=""
for i in {1..30}; do                                   # find the new ParaView process
    for p in $(pgrep -f "$APP/Contents/MacOS/paraview"); do [[ " $before " == *" $p "* ]] || pid=$p; done
    [ -n "$pid" ] && break; sleep 1
done
[ -n "$pid" ] || { echo "ParaView did not start"; exit 1; }
echo "ParaView started (pid $pid), loading ..."
last=0; still=0                                        # loaded = memory has stopped growing for 3 s
for i in {1..120}; do
    sleep 1
    rss=$(ps -o rss= -p $pid 2>/dev/null | tr -d ' '); [ -z "$rss" ] && { echo "ParaView exited"; exit 1; }
    if [ $i -gt 5 ] && [ $(( rss - last )) -lt 5000 ]; then still=$((still + 1)); else still=0; fi
    last=$rss; [ $still -ge 3 ] && break
done
osascript <<EOF >/dev/null 2>&1 && echo "window redrawn" || echo "Could not resize the window automatically (allow Accessibility for this app, see the top of this file). Resize it by hand once."
tell application "System Events" to tell (first process whose unix id is $pid)
    set frontmost to true
    set s to size of window 1
    set size of window 1 to {(item 1 of s) - 1, item 2 of s}
    delay 0.3
    set size of window 1 to s
end tell
EOF
