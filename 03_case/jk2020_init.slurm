#!/bin/bash
#SBATCH -J jk2020_init
#SBATCH -p skx-dev
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -t 00:15:00
#SBATCH -A TG-MCH260175
#SBATCH -o jk2020_init_%j.log
#
# Initialize the new case 03_case/jk2020_driver_of8 (Johnson & Kercher 2020, Sec. 5.4: driver + primer
# + two hot circles, gas at rest). blockMesh -> setFields -> checks -> 2 serial solver steps.
# Submit from $SCRATCH/ozone_detonation/logs:   cd $SCRATCH/ozone_detonation/logs; sbatch ~/ozone_detonation/03_case/jk2020_init.slurm
#
# Output: $SCRATCH/ozone_detonation/jk2020_init   (initialized case, ready for decomposePar)
#         copy of 0/ + logs in $WORK/ozone_detonation/jk2020_init_<jobid>   (kept; $WORK is not purged)

set -u
case "${SLURM_SUBMIT_DIR:-}" in "$HOME"|"$HOME"/*) echo "WARNING: submitted from \$HOME ($SLURM_SUBMIT_DIR); submit from \$SCRATCH instead";; esac
source ~/ozone_detonation/01_environment/env.sh           # OpenFOAM 8
module load python/3.12.11 > /dev/null 2>&1
source $WORK/venvs/znd/bin/activate                         # numpy for the checks

CASE_SRC=~/ozone_detonation/03_case/jk2020_driver_of8
RUN=$SCRATCH/ozone_detonation/jk2020_init
rm -rf "$RUN"; mkdir -p "$RUN"; cp -r "$CASE_SRC"/{0,constant,system} "$RUN"/
cd "$RUN"
echo "== Job $SLURM_JOB_ID on $(hostname) at $(date); case: $RUN (repo commit $(git -C ~/ozone_detonation rev-parse --short HEAD))"

echo "== [1] blockMesh + checkMesh"
blockMesh > log.blockMesh 2>&1 || { tail -20 log.blockMesh; exit 1; }
checkMesh > log.checkMesh 2>&1; grep -E "cells:|Mesh OK|\*\*\*" log.checkMesh

echo "== [2] setFields"
setFields > log.setFields 2>&1 || { tail -30 log.setFields; exit 1; }
grep -E "Setting|Adding|selected|End" log.setFields

echo "== [3] checks (every cell against its region; circles at the same x)"
python ~/ozone_detonation/03_case/verify_jk2020.py | tee log.verify
VERIFY=${PIPESTATUS[0]}

echo "== [4] OpenFOAM reads the fields: 2 serial steps on a throwaway copy"
rm -rf ../jk2020_readtest; mkdir ../jk2020_readtest; cp -r 0 constant system ../jk2020_readtest/
( cd ../jk2020_readtest
  foamDictionary -entry endTime -set 2e-9 system/controlDict > /dev/null
  foamDictionary -entry writeInterval -set 1 system/controlDict > /dev/null
  detonationFoam_V2.0 > log.readtest 2>&1
  grep -E "solverType|species|^Time =|min/max|FATAL|Floating" log.readtest | head -20; tail -3 log.readtest
  cp log.readtest "$RUN"/ )

echo "== [5] save to \$WORK"
SAVE=$WORK/ozone_detonation/jk2020_init_$SLURM_JOB_ID; mkdir -p $SAVE
cp -r 0 system/setFieldsDict log.* $SAVE/
echo "saved to $SAVE"
echo "== END $(date); verification exit code $VERIFY"
