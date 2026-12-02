#!/bin/bash
#SBATCH -J det_milestones
#SBATCH -p skx-dev
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -t 01:00:00
#SBATCH -A TG-MCH260175
#SBATCH -o det_milestones_%j.log
#
# Soot foil + field plots every 0.1 m of front travel (read-only on the run's processor data).
# For each milestone x_m (default 0.1 0.2 0.3 0.4 m, plus "end" once the run has stopped at SW_LIMIT) that the
# leading shock has passed: take the FIRST 1 us save at or after the crossing, then
#   1. reconstructParMesh + reconstructPar of that save (maxp p T cellLevel U and the 9 species)
#   2. cell centres with TACC's OpenFOAM 12 (OpenFOAM 8 function objects crash, see analyze.slurm)
#   3. analyze_prop.py with T_MAX = that save: shock_speed.png (up to that time), fields_final.png
#      (maxp soot foil, p, T), fields_species.png (Ux + 9 species), maxp_zoom.png, maxp_spectra.png, JSON
#   4. copy plots + the reconstructed save (ParaView-ready: case.foam) to
#      $WORK/ozone_detonation/runs/$RUN_NAME/milestones/x<label>m/   (kept; $WORK is not purged)
# Milestones already done (.done marker in $WORK) are skipped, so submit it after every run job:
#     cd $SCRATCH/ozone_detonation/logs; sbatch ~/ozone_detonation/05_runs/milestones.slurm
# Choose the distances yourself with -t (metres, comma-separated; arguments after the script name go to the script):
#     sbatch ~/ozone_detonation/05_runs/milestones.slurm -t 0.3,0.475     -> folders x0.300m and x0.475m
#   With -t only those distances are made (no automatic "end"). A distance the front reached after the last save
#   (e.g. 0.475 m, where the run stops between two saves) uses the last save, once the run has stopped.
# Variables: RUN_NAME (default jk2020), MILESTONES (default "0.1 0.2 0.3 0.4"; -t overrides it), END_X (default
# 0.47: the run counts as stopped when the front got this far; without -t its final save becomes milestone "end").
# Cost: about 6-10 min per milestone on 1 core; 1 node x <= 1 h = at most 1 SU. A milestone is not started
# with less than 12 min left; the next submission picks it up.

set -u
case "${SLURM_SUBMIT_DIR:-}" in "$HOME"|"$HOME"/*) echo "WARNING: submitted from \$HOME ($SLURM_SUBMIT_DIR); submit from \$SCRATCH instead";; esac
RUN_NAME=${RUN_NAME:-jk2020}
MILESTONES=${MILESTONES:-"0.1 0.2 0.3 0.4"}
END_X=${END_X:-0.47}
WANT_END=1                                          # automatic "end" milestone; off when -t is given
while [ $# -gt 0 ]; do
    case "$1" in
        -t) [ $# -ge 2 ] || { echo "-t needs distances, e.g. -t 0.3,0.475"; exit 1; }
            MILESTONES=$(echo "$2" | tr ',' ' '); WANT_END=0; shift 2;;
        *)  echo "unknown option '$1' (use: -t 0.3,0.475)"; exit 1;;
    esac
done
for m in $MILESTONES; do
    [[ $m =~ ^[0-9]*\.?[0-9]+$ ]] || { echo "not a distance in metres: '$m' (use: -t 0.3,0.475)"; exit 1; }
done
echo "== milestones requested (m): $MILESTONES$([ $WANT_END = 1 ] && echo ' + end')"
source ~/ozone_detonation/01_environment/env.sh
module load python/3.12.11 > /dev/null 2>&1
source $WORK/venvs/znd/bin/activate
export MPLBACKEND=Agg
RUN=$SCRATCH/ozone_detonation/$RUN_NAME; cd "$RUN" || exit 1
SAVE=$WORK/ozone_detonation/runs/$RUN_NAME/milestones; mkdir -p $SAVE
LOGS=$(ls log.detonationFoam.* | sort -t. -k3 -n | paste -sd, -)
echo "== Job $SLURM_JOB_ID: $RUN; solver logs: $LOGS"

# ---------------------------------------------------------------- which saves are milestones
python - "$LOGS" "$MILESTONES" "$END_X" "$WANT_END" > milestones.txt <<'EOF'
import sys, os, numpy as np
logs, ms, end_x = sys.argv[1].split(","), [float(v) for v in sys.argv[2].split()], float(sys.argv[3])
want_end = sys.argv[4] == "1"
t, xs = [], []
for lp in logs:                                   # same merge rule as analyze_prop.py
    lt, lx, cur = [], [], None
    for line in open(lp):
        if line.startswith("Time = "): cur = float(line.split()[2])
        elif line.startswith("Leading shock location") and cur is not None: lt.append(cur); lx.append(float(line.split()[-2]))
    if lt:
        keep = [i for i, tt in enumerate(t) if tt < lt[0]]
        t = [t[i] for i in keep] + lt; xs = [xs[i] for i in keep] + lx
t, xs = np.array(t), np.array(xs)
saves = sorted((float(d), d) for d in os.listdir("processor0") if d[0].isdigit() and float(d) > 0)
print(f"# front now x = {xs[-1]:.4f} m at t = {t[-1]*1e6:.2f} us; {len(saves)} saves", file=sys.stderr)
for m in ms:
    hit = np.nonzero(xs >= m)[0]
    if hit.size == 0:
        print(f"# x = {m:.3f} m: not reached (front at {xs[-1]:.4f} m)", file=sys.stderr); continue
    tc = t[hit[0]]
    s = [d for v, d in saves if v >= tc - 1e-12]
    if not s and xs[-1] >= end_x:                  # reached after the last save, run has stopped: use the last save
        s = [saves[-1][1]]
        print(f"# x = {m:.3f} m reached at t = {tc*1e6:.2f} us, after the last save; using the last save {s[0]}", file=sys.stderr)
    if s: print(f"{m:.3f} {s[0]} {tc:.4e} {np.interp(float(s[0]), t, xs):.4f}")
    else: print(f"# x = {m:.3f} m: reached after the last save; the run is still going, a later submission makes it", file=sys.stderr)
if want_end and xs[-1] >= end_x:                   # run finished at SW_LIMIT: its last save
    print(f"end {saves[-1][1]} {t[-1]:.4e} {np.interp(saves[-1][0], t, xs):.4f}")
EOF
echo "   milestones reached (label, save, crossing time, front at the save):"; sed 's/^/   /' milestones.txt

# ---------------------------------------------------------------- one milestone at a time
left() { squeue -h -j $SLURM_JOB_ID -o %L | awk -F: '{ if (NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }'; }
FIELDS='(maxp p T cellLevel U H2 O2 H2O OH H O HO2 H2O2 AR)'
while read -r LABEL T TC XS; do
    DEST=$SAVE/x${LABEL}m
    [ -f $DEST/.done ] && { echo "== x = $LABEL m (save $T): done earlier, skipped"; continue; }
    [ "$(left)" -lt 720 ] && { echo "== less than 12 min left: x = $LABEL m and later wait for the next submission"; break; }
    echo "== x = $LABEL m: save t = $T s (front crossed at $TC s; front at the save $XS m)"
    reconstructParMesh -time "$T" -mergeTol 1e-6 > log.reconstructParMesh.$T 2>&1 || { tail -20 log.reconstructParMesh.$T; continue; }
    reconstructPar -time "$T" -fields "$FIELDS" > log.reconstructPar.$T 2>&1 || { tail -20 log.reconstructPar.$T; continue; }
    CC=$SCRATCH/ozone_detonation/${RUN_NAME}_cellcentres; rm -rf $CC; mkdir -p $CC/0 $CC/constant
    cp -r "$T"/polyMesh $CC/constant/polyMesh; cp -r system $CC/
    (   module purge > /dev/null 2>&1; module load TACC > /dev/null 2>&1; module load openfoam/12 > /dev/null 2>&1
        cd $CC; foamDictionary -entry libs -remove system/controlDict > /dev/null 2>&1
        foamPostProcess -func writeCellCentres -time 0 ) > log.writeCellCentres.$T 2>&1
    cp $CC/0/Ccx $CC/0/Ccy "$T"/ || { tail -20 log.writeCellCentres.$T; continue; }
    OUT=$RUN/milestones/x${LABEL}m; mkdir -p $OUT
    T_MAX=$T python ~/ozone_detonation/05_runs/analyze_prop.py "$LOGS" "$T" $OUT > $OUT/analyze.log 2>&1 \
        || { tail -20 $OUT/analyze.log; continue; }
    grep -E '"t_end_us"|"x_end_mm"|"D_linear_fit_last_100us"|"cells"' $OUT/prop_summary.json | sed 's/^/   /'
    # plots + ParaView-ready reconstructed save
    mkdir -p $DEST/paraview/constant $DEST/paraview/system
    cp $OUT/* $DEST/
    cp -r "$T" $DEST/paraview/; rm -f $DEST/paraview/$T/Ccx $DEST/paraview/$T/Ccy
    cp -r constant/polyMesh $DEST/paraview/constant/ 2>/dev/null || cp -r "$T"/polyMesh $DEST/paraview/constant/
    # retry: a run job starting at the same time rewrites controlDict, and cp then skips it (seen at 0.3 m)
    for k in 1 2 3 4 5; do cp system/controlDict $DEST/paraview/system/ 2>/dev/null && break; sleep 5; done
    [ -s $DEST/paraview/system/controlDict ] || echo "   WARNING: system/controlDict not copied"
    touch $DEST/paraview/case.foam
    echo "x = $LABEL m, save t = $T s, front crossed at t = $TC s, front at the save $XS m, job $SLURM_JOB_ID" > $DEST/README.txt
    touch $DEST/.done
    echo "   -> $DEST ($(du -sh $DEST | cut -f1))"; ls $DEST | tr '\n' ' '; echo
done < <(grep -v '^#' milestones.txt)
echo "== END $(date)"
