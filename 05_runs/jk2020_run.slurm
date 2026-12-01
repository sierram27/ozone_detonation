#!/bin/bash
#SBATCH -J det_jk2020
#SBATCH -p skx-dev
#SBATCH -N 2
#SBATCH -n 96
#SBATCH -t 02:00:00
#SBATCH -A TG-MCH260175
#SBATCH -o det_jk2020_%j.log
#
# Run the paper-initialized case (03_case/jk2020_driver_of8: Johnson & Kercher 2020 Sec. 5.4, driver +
# two hot circles, gas at rest) from t = 0 until the leading shock reaches x = 0.475 m.
#
# Submit it yourself, from $SCRATCH (see docs/GUIDE.md, part 9):
#     cd $SCRATCH/ozone_detonation/logs
#     sbatch ~/ozone_detonation/05_runs/jk2020_run.slurm
# The first job sets up and decomposes the run ($SCRATCH/ozone_detonation/jk2020). When a job ends before
# 0.475 m (2 h limit, or a system cancellation), submit the SAME command again: it continues from the
# latest 1 us save. After any job, milestones.slurm makes the plots for every 0.1 m reached so far.
#
# Estimate: about 0.46 m at about 1.6-1.7 mm/us = about 280-300 us, at about 75-85 s per us on 2 nodes
# = about 6-7 h = 4 jobs. Cost: 2 nodes x 2 h = 4 SU per job, about 14-16 SU in total.
#
# The work is done by smoke.slurm (setup/restart, solver with time guard, log summary, logs copied to $WORK).
# This file only fixes the settings for this run (RUN_NAME and INIT can be given with sbatch --export, e.g. a new
# run from the saved circle start: --export=ALL,RUN_NAME=jk2020b,INIT=$WORK/ozone_detonation/jk2020_init_case):
export RUN_NAME=${RUN_NAME:-jk2020}                           # run folder $SCRATCH/ozone_detonation/jk2020
export INIT=${INIT:-$SCRATCH/ozone_detonation/jk2020_init}    # from 03_case/jk2020_init.slurm (job 3776826);
                                       # kept copy: $WORK/ozone_detonation/jk2020_init_case
export CASE_SRC=$HOME/ozone_detonation/03_case/jk2020_driver_of8
export END_TIME=4e-4      # backstop only; the shock-position stop should end the run near 290 us
export WRITE_INT=1e-6     # save every 1 us (restart points and milestone choice)
export SW_LIMIT=0.475     # stop when the leading shock reaches x = 0.475 m

set -u
# Safety: a NEW run needs the initialized case. It is in $SCRATCH (purged after 10 days); if it is gone,
# rerun 03_case/jk2020_init.slurm first (2 min, 1 core).
if [ ! -f "$SCRATCH/ozone_detonation/$RUN_NAME/.decomposed_ok" ] && [ ! -f "$INIT/0/T" ]; then
    echo "ERROR: new run, but $INIT has no 0/T. Run 03_case/jk2020_init.slurm first."; exit 1
fi
bash ~/ozone_detonation/05_runs/smoke.slurm
