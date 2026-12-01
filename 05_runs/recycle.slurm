#!/bin/bash
#SBATCH -J det_recycle
#SBATCH -p skx-dev
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -t 00:30:00
#SBATCH -A TG-MCH260175
#SBATCH -o det_recycle_%j.log
#
# Window recycling ("option B"): move the detonation back in the 0.5 m channel so it can keep going.
# Three ways (MODE):
#   MODE=cut (default, "cut and append"):
#     1. reconstruct the latest save of run SRC_RUN (reconstructParMesh + reconstructPar; reconstructPar
#        also rebuilds the refinement data cellLevel, pointLevel, refinementHistory)
#     2. new run folder NEW_RUN: case settings from the repo, fresh-gas fields
#     3. recycle_fields.py cut: keep the solver's own refined cells at x >= SHIFT EXACTLY (mesh, values and
#        refinement data, no averaging), shift them left by SHIFT, drop x < SHIFT (burned gas), and append
#        SHIFT m of fresh 0.5 mm base cells on the right. The new mesh goes to NEW_RUN/constant/polyMesh.
#     4. checks (recycle_fields.py self-check + check, OpenFOAM checkMesh)
#     5. decomposePar (carries the refinement data to the 96 processors) -> ready for cycle_run.slurm
#   MODE=prepared: the cut was already made elsewhere (e.g. with recycle_fields.py on a laptop) and uploaded
#     to $SCRATCH/ozone_detonation/NEW_RUN (constant/polyMesh with refinement data, <time>/ fields,
#     ambient.json, MANIFEST.md5). The job verifies the upload against MANIFEST.md5, adds the case settings
#     from the repo and does steps 4-5 only (checks, checkMesh, decomposePar). The source is not touched.
#   MODE=average (the first version, used for job 3740666):
#     the shifted solution is averaged onto the plain 0.5 m base mesh (recycle_fields.py map: every 0.5 mm
#     base cell gets the area-weighted average of the 1, 4 or 16 source cells inside it, maxp their maximum).
#     (OpenFOAM 8 mapFields was tried first and was still searching cells after 15 min, job 3740579.)
# Lab position = domain position + OFFSET. OFFSET adds up over cycles; it is written to
# $SCRATCH/ozone_detonation/$NEW_RUN/recycle_info.txt (and to $WORK/ozone_detonation/runs/$NEW_RUN).
# The source run is not changed, except that its latest save is reconstructed (needed for the cut).
# MODE=cut also keeps the new start, ParaView-ready, in $WORK/ozone_detonation/runs/$NEW_RUN/start_<time>/ (step [6]).
#
# Usage (submit from $SCRATCH/ozone_detonation/logs):
#   sbatch --export=ALL,SRC_RUN=prop1,NEW_RUN=prop1_cycle1 ~/ozone_detonation/05_runs/recycle.slurm      (MODE=cut)
#   sbatch --export=ALL,MODE=prepared,SRC_RUN=prop1,NEW_RUN=prop1_cycle1 ~/ozone_detonation/05_runs/recycle.slurm   (uploaded cut)
#   sbatch --export=ALL,SRC_RUN=prop1_cycle1,NEW_RUN=prop1_cycle2 ~/ozone_detonation/05_runs/recycle.slurm   (next cycle)
# Variables: MODE (cut | prepared | average, default cut), SRC_RUN (default prop1), NEW_RUN (default prop1_cycle1), SHIFT (default 0.30 m),
#            NP (default 96 = MPI ranks of the next run, for decomposePar)
# Cost: 1 node, about 10 min (limit 30 min) = at most 0.5 SU.
# What mapping does to the solution, and why: 05_runs/README.md, "Window recycling".

set -u
case "${SLURM_SUBMIT_DIR:-}" in "$HOME"|"$HOME"/*) echo "WARNING: submitted from \$HOME ($SLURM_SUBMIT_DIR); submit from \$SCRATCH instead";; esac
SRC_RUN=${SRC_RUN:-prop1}
NEW_RUN=${NEW_RUN:-prop1_cycle1}
SHIFT=${SHIFT:-0.30}
MODE=${MODE:-cut}
case "$MODE" in cut|average|prepared) ;; *) echo "ERROR: MODE must be cut, average or prepared"; exit 1;; esac
NP=${NP:-96}
L=0.5; NCELLS=120000; DXC=0.0005      # base mesh (system/blockMeshDict: 1000 x 120 cells, 0.5 x 0.06 m)
FIELDS="p T U maxp H H2 O O2 OH H2O HO2 H2O2 AR"

source ~/ozone_detonation/01_environment/env.sh
# Python in a subshell, so the OpenFOAM environment is not changed
py() { ( module load python/3.12.11 > /dev/null 2>&1; python3 ~/ozone_detonation/05_runs/recycle_fields.py "$@" ); }

SRC=$SCRATCH/ozone_detonation/$SRC_RUN
NEW=$SCRATCH/ozone_detonation/$NEW_RUN
MAPSRC=$SCRATCH/ozone_detonation/${NEW_RUN}_mapsource      # temporary shifted copy of the source
CASE_SRC=~/ozone_detonation/03_case/coarse_mesh_slip_of8
echo "== Job $SLURM_JOB_ID on $(hostname) at $(date)"

[ -f "$SRC/.decomposed_ok" ] || { echo "ERROR: $SRC is not a run folder (no .decomposed_ok)"; exit 1; }
[ "$SRC" != "$NEW" ] || { echo "ERROR: NEW_RUN must differ from SRC_RUN"; exit 1; }
[ -f "$NEW/.decomposed_ok" ] && { echo "ERROR: $NEW already exists and is complete. Pick another NEW_RUN (nothing was changed)."; exit 1; }
if [ "$MODE" = prepared ]; then
    [ -f "$NEW/MANIFEST.md5" ] || { echo "ERROR: MODE=prepared needs the uploaded $NEW with MANIFEST.md5"; exit 1; }
else
    [ -d "$NEW" ] && { echo "   removing incomplete $NEW from an earlier failed attempt"; rm -rf "$NEW"; }
fi
rm -rf "$MAPSRC"

cd "$SRC"
T=$(ls -d processor0/[0-9]* | sed 's|processor0/||' | sort -g | tail -1)
PREV=$(sed -n 's/^OFFSET=//p' recycle_info.txt 2>/dev/null); PREV=${PREV:-0}
OFFSET=$(awk -v a="$PREV" -v b="$SHIFT" 'BEGIN { print a + b }')
echo "== Source $SRC, latest save t = $T s; shift $SHIFT m; lab offset $PREV -> $OFFSET m"
echo "== New run $NEW (MODE=$MODE)"

# ---------------------------------------------------------------- [1] reconstruct the source save
if [ "$MODE" = prepared ]; then
echo "== [1] skipped (MODE=prepared: the cut was made from the reconstructed save beforehand)"
else
echo "== [1] reconstruct t = $T"
if [ ! -f "$T/polyMesh/faces" ]; then
    reconstructParMesh -time "$T" -mergeTol 1e-6 > log.reconstructParMesh.recycle 2>&1 || { tail -20 log.reconstructParMesh.recycle; exit 1; }
fi
reconstructPar -time "$T" -fields "($FIELDS)" > log.reconstructPar.recycle 2>&1 || { tail -20 log.reconstructPar.recycle; exit 1; }
grep -m1 note "$T/polyMesh/owner" | sed 's/^ */   source mesh: /'
fi

if [ "$MODE" = prepared ]; then
# ---------------------------------------------------------------- [2]+[3] uploaded run folder
echo "== [2] uploaded run folder: verify it, add the case settings from $CASE_SRC"
cd "$NEW"
md5sum --quiet -c MANIFEST.md5 || { echo "ERROR: upload does not match MANIFEST.md5 (incomplete or changed copy)"; exit 1; }
echo "   $(wc -l < MANIFEST.md5) files match MANIFEST.md5"
[ -f "$T/p" ] || { echo "ERROR: uploaded fields are not at the source's latest time $T"; exit 1; }
for f in cellLevel pointLevel refinementHistory; do
    [ -f constant/polyMesh/$f ] || { echo "ERROR: uploaded constant/polyMesh/$f missing"; exit 1; }
done
mv constant/polyMesh polyMesh.uploaded
rm -rf constant system case.foam
cp -r "$CASE_SRC"/{constant,system} .
rm -rf constant/polyMesh; mv polyMesh.uploaded constant/polyMesh
AMB=$NEW/ambient.json
echo "== [3] cut: made before upload ($(grep -m1 note constant/polyMesh/owner | sed 's/^ *//'))"
fi

if [ "$MODE" = cut ]; then
# ---------------------------------------------------------------- [2] new run folder with fresh gas
echo "== [2] new run folder: settings from $CASE_SRC, fresh-gas fields"
for f in cellLevel pointLevel refinementHistory; do
    [ -f "$T/polyMesh/$f" ] || { echo "ERROR: $SRC/$T/polyMesh/$f missing (refinement data not reconstructed)"; exit 1; }
done
mkdir -p "$NEW"; cd "$NEW"
cp -r "$CASE_SRC"/{constant,system} .
rm -rf constant/polyMesh
AMB=$NEW/ambient.json
py ambient "$SRC/$T" "$AMB" || exit 1
py target "$CASE_SRC/0" "$T" "$AMB" || exit 1

# ---------------------------------------------------------------- [3] cut and append
echo "== [3] cut at x = $SHIFT m, shift left, append $SHIFT m of fresh base cells"
py cut "$SRC/$T" "$T" constant/polyMesh "$SHIFT" $L $DXC || exit 1
fi

if [ "$MODE" = cut ] || [ "$MODE" = prepared ]; then

# ---------------------------------------------------------------- [4] checks
echo "== [4] checks"
py check "$T" "$AMB" constant/polyMesh $L "$SHIFT" "$OFFSET" || exit 1
checkMesh -latestTime > log.checkMesh 2>&1
grep -E "^ *(cells|points|faces):|Mesh OK|Failed [0-9]+ mesh check|\*\*\*" log.checkMesh | sed 's/^ */   checkMesh: /'
if ! grep -q "Mesh OK" log.checkMesh; then
    # The source mesh is refined the same way; compare with it before deciding (sets are written to a copy)
    echo "   checkMesh did not report 'Mesh OK'; checking the source mesh for comparison"
    CHK=$SCRATCH/ozone_detonation/${NEW_RUN}_checksrc; rm -rf "$CHK"; mkdir -p "$CHK/constant"
    cp -r "$CASE_SRC/system" "$CHK/"; cp -r "$SRC/$T/polyMesh" "$CHK/constant/"
    checkMesh -case "$CHK" > log.checkMesh.source 2>&1
    grep -E "Mesh OK|Failed [0-9]+ mesh check|\*\*\*" log.checkMesh.source | sed 's/^ */   source checkMesh: /'
    nf() { sed -n 's/.*Failed \([0-9]*\) mesh check.*/\1/p' "$1" | tail -1; }
    NN=$(nf log.checkMesh); NS=$(nf log.checkMesh.source); rm -rf "$CHK"
    [ "${NN:-0}" -le "${NS:-0}" ] || { echo "ERROR: new mesh fails more checkMesh tests ($NN) than the source ($NS)"; exit 1; }
    echo "   same or fewer checkMesh failures as the source mesh ($NN vs ${NS:-0}): accepted"
fi
else
# ---------------------------------------------------------------- [2] shifted copy
echo "== [2] shifted copy in $MAPSRC"
mkdir -p "$MAPSRC/$T"
cp -r "$T/polyMesh" "$MAPSRC/$T/"
for f in $FIELDS; do cp "$T/$f" "$MAPSRC/$T/" || exit 1; done
py shift "$MAPSRC/$T/polyMesh/points" "-$SHIFT" || exit 1
py ambient "$MAPSRC/$T" "$MAPSRC/ambient.json" || exit 1

# ---------------------------------------------------------------- [3] new run folder with fresh gas
echo "== [3] new run folder: settings from $CASE_SRC, base mesh from $SRC/constant, fresh gas everywhere"
mkdir -p "$NEW"; cd "$NEW"
cp -r "$CASE_SRC"/{constant,system} .
rm -rf constant/polyMesh; cp -r "$SRC/constant/polyMesh" constant/
grep -q "nCells: $NCELLS " constant/polyMesh/owner || { echo "ERROR: $SRC/constant/polyMesh is not the $NCELLS-cell base mesh"; exit 1; }
py target "$CASE_SRC/0" "$T" "$MAPSRC/ambient.json" || exit 1

# ---------------------------------------------------------------- [4] map
echo "== [4] map: average the shifted source cells onto the base cells"
py map "$MAPSRC/$T" "$T" constant/polyMesh $DXC || exit 1
py check "$T" "$MAPSRC/ambient.json" constant/polyMesh $L "$SHIFT" "$OFFSET" || exit 1
cp "$MAPSRC/ambient.json" .
fi

# ---------------------------------------------------------------- [5] decompose (as in smoke.slurm)
NY=$((NP / 16)); [ $((16 * NY)) -eq "$NP" ] || { echo "ERROR: NP=$NP must be a multiple of 16"; exit 1; }
sed -i -E "s/^numberOfSubdomains.*/numberOfSubdomains $NP;/; s/n +\(16 8 1\);/n               (16 $NY 1);/" system/decomposeParDict
grep -q "(16 $NY 1)" system/decomposeParDict || { echo "ERROR: decomposeParDict edit failed"; exit 1; }
echo "== [5] decomposePar: simple (16 $NY 1) = $NP subdomains"
decomposePar -force -time "$T" > log.decomposePar 2>&1 || { tail -30 log.decomposePar; exit 1; }
grep -E "^Number of processor faces|^Max number of cells" log.decomposePar | sed 's/^/   /'
if [ "$MODE" != average ]; then
    for f in cellLevel pointLevel refinementHistory; do
        [ -f processor0/constant/polyMesh/$f ] || { echo "ERROR: decomposePar did not write $f for the processors"; exit 1; }
    done
    echo "   refinement data decomposed: processor0/constant/polyMesh has cellLevel pointLevel refinementHistory"
    # The new run's start as a ParaView-ready OpenFOAM case (mesh from constant/polyMesh, all fields at $T), to
    # compare with the source save: moved +SHIFT in x, the kept part must match cell for cell. Opens with pv and is
    # the NEW_CASE of compare_cut_paraview.py. (Until 2026-12-01 this step wrote a VTK file with foamToVTK.)
  if [ "$MODE" = cut ]; then
    START=$WORK/ozone_detonation/runs/$NEW_RUN/start_$T
    echo "== [6] the new start as an OpenFOAM case for ParaView: $START"
    rm -rf "$START"; mkdir -p "$START/$T" "$START/constant" "$START/system"
    for f in $FIELDS; do cp "$T/$f" "$START/$T/" || exit 1; done
    cp -r constant/polyMesh "$START/constant/" && cp system/controlDict "$START/system/" && touch "$START/case.foam" || exit 1
    echo "   $(du -sh "$START" | cut -f1): $(ls "$START/$T" | tr '\n' ' ')"
  fi
fi
ls processor0/"$T" | tr '\n' ' ' | sed 's/^/   processor0\/'"$T"': /'; echo

printf "SOURCE=%s\nSOURCE_TIME=%s\nSHIFT=%s\nOFFSET=%s\nMODE=%s\nJOB=%s\n" "$SRC_RUN" "$T" "$SHIFT" "$OFFSET" "$MODE" "$SLURM_JOB_ID" > recycle_info.txt
touch .decomposed_ok
rm -rf "$MAPSRC"

SAVE=$WORK/ozone_detonation/runs/$NEW_RUN; mkdir -p "$SAVE"
cp recycle_info.txt log.decomposePar "$SAVE"/; [ -f log.checkMesh ] && cp log.checkMesh "$SAVE"/
echo "== END $(date): $NEW is ready. Lab position = domain position + $OFFSET m."
echo "   Next: sbatch --export=ALL,RUN_NAME=$NEW_RUN ~/ozone_detonation/05_runs/cycle_run.slurm"
