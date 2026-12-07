#!/bin/zsh
# Open results in ParaView on the Mac, with no manual step (alias:  pv).
#   pv prop1 0.00026          local_data/prop1_0.00026            (name + time)
#   pv jk2020 0.1             local_data/jk2020_x0.100m           (milestone; red line at the milestone x)
#   pv prop1_cycle1           local_data/prop1_cycle1_0.000441    (a unique start of a folder name is enough)
#   pv prop1_cycle1_cut 0.00026   a folder + the time to show (default: its latest save)
#   pv ~/some/case/folder     any OpenFOAM case folder (reconstructed or decomposed), any path
#   pv some/file.vtu          a data file (.vtu, .vtk, case.foam)
#   pv strip                  prop1 + cycle 1 strip, lab 0 - 0.8 m (05_runs/paraview_strip.py)
#   pv strip jk2020           jk2020 + its newest cycle-1 save, lab 0 - 0.8 m
#   LINES="0.3 0.474" pv ...  red marker lines at these x (m)
# Opens on the soot foil (maxp); switch to T, p, U, species with the colour drop-down (05_runs/paraview_case.py).
# Why the resize at the end: ParaView 6.2.1 on this Mac loads the data at startup but does not redraw its window
# until it is resized. This script waits until the data is loaded, then changes the window size by 1 pixel and back.
# Needs once: System Settings > Privacy & Security > Accessibility > the app you run it from (VS Code / Terminal).
set -u
REPO=$HOME/Documents/Research/repos/ozone_detonation
LD=$REPO/local_data
APP=/Applications/ParaView-6.2.1.app
NAME=${1:-}; TIME=${2:-}
[ -z "$NAME" ] && { sed -n '2,11p' $0; echo "folders in $LD:"; ls -d $LD/*/ | xargs -n1 basename; exit 1; }

ENVS=()
if [ "$NAME" = strip ]; then
    PY=$REPO/05_runs/paraview_strip.py
    [ -n "$TIME" ] && ENVS+=(--env "STRIP=$TIME")         # pv strip jk2020
    echo "strip: ${TIME:-prop1}"
else
    PY=$REPO/05_runs/paraview_case.py
    CASE=""
    if [ -e "$NAME" ]; then CASE=$NAME                 # a folder or a file (case.foam, .vtu, .vtk)
    elif [ -n "$TIME" ] && [ -d "$LD/${NAME}_$TIME" ]; then CASE=$LD/${NAME}_$TIME; TIME=""
    elif [ -n "$TIME" ] && [ -d "$LD/${NAME}_x$(printf %.3f $TIME)m" ]; then CASE=$LD/${NAME}_x$(printf %.3f $TIME)m; TIME=""
    elif [ -d "$LD/$NAME" ]; then CASE=$LD/$NAME
    else
        m=( $LD/${NAME}*(N/) )
        if [ ${#m} -eq 1 ]; then CASE=${m[1]}
        elif [ ${#m} -eq 0 ]; then echo "no result folder for '$NAME' in $LD:"; ls -d $LD/*/ | xargs -n1 basename; exit 1
        else echo "'$NAME' matches several folders, say which one:"; for f in $m; do basename $f; done; exit 1
        fi
    fi
    CASE=${CASE:A}
    ENVS+=(--env "CASE=$CASE")
    [ -n "$TIME" ] && ENVS+=(--env "TIME=$TIME")
    echo "case: $CASE${TIME:+   time: $TIME}"
fi
[ -n "${LINES:-}" ] && ENVS+=(--env "LINES=$LINES")

before=$(pgrep -f "$APP/Contents/MacOS/paraview" | tr '\n' ' ')
open -n -a "$APP" "${ENVS[@]}" --args --script="$PY"
pid=""
for i in {1..30}; do                                   # find the new ParaView process
    for p in $(pgrep -f "$APP/Contents/MacOS/paraview"); do [[ " $before " == *" $p "* ]] || pid=$p; done
    [ -n "$pid" ] && break; sleep 1
done
[ -n "$pid" ] || { echo "ParaView did not start"; exit 1; }
echo "ParaView started (pid $pid), loading ..."
last=0; still=0                                        # loaded = memory has stopped growing for 3 s
for i in {1..180}; do
    sleep 1
    rss=$(ps -o rss= -p $pid 2>/dev/null | tr -d ' '); [ -z "$rss" ] && { echo "ParaView exited"; exit 1; }
    if [ $i -gt 5 ] && [ $(( rss - last )) -lt 5000 ]; then still=$((still + 1)); else still=0; fi
    last=$rss; [ $still -ge 3 ] && break
done
osascript <<EOF >/dev/null 2>&1 && echo "window redrawn" || echo "Could not resize the window automatically (allow Accessibility for this app, see the top of this file). Resize it by hand once."
tell application "System Events" to tell (first process whose unix id is $pid)
    set frontmost to true
    -- a harmless reader message (decomposed cases) opens "Output Messages" in front: close it
    try
        click (first button of window "Output Messages" whose subrole is "AXCloseButton")
    end try
    -- resize the MAIN window (title "ParaView 6.2.1"), not whichever window is in front
    set w to (first window whose name starts with "ParaView")
    perform action "AXRaise" of w
    set s to size of w
    set size of w to {(item 1 of s) - 1, item 2 of s}
    delay 0.3
    set size of w to s
end tell
EOF
