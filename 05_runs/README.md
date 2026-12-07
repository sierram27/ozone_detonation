# 05_runs: running the detonation in parallel

`smoke.slurm` runs the ZND-initialized case (Step 4) with `detonationFoam_V2.0` on many cores.
The same script does the smoke test and longer runs, and it can continue (restart) a run.

## How to use it
Run all of these on a Stampede3 login node **from `$SCRATCH/ozone_detonation/logs`** (`mkdir -p` it first), never from `$HOME` (TACC guidance). The commands below assume `S=~/ozone_detonation/05_runs`:
```bash
sbatch $S/smoke.slurm                                     # smoke test: run "smoke", 2 nodes, until 2 us
sbatch --export=ALL,END_TIME=4e-6 $S/smoke.slurm          # continue the same run to 4 us (restart)
sbatch --export=ALL,RUN_NAME=prop1,END_TIME=2e-5 -t 02:00:00 $S/smoke.slurm   # new run, longer wall time
sbatch --export=ALL,RECONSTRUCT=1 $S/smoke.slurm          # also merge the latest time into one case
squeue -u $USER                                           # is it queued / running?
tail -f det_smoke_<jobid>.log                             # the script's own progress (in the logs dir)
tail -f $SCRATCH/ozone_detonation/smoke/log.detonationFoam.<jobid>   # the solver log
scancel <jobid>                                           # stop a job
```
**Check the cost first.** On `skx-dev`, 1 node-hour = 1 SU. Any job with more than 2 nodes or longer than 30 min needs the user's approval (`AGENTS.md`).

## What the script does
| Stage | What happens | Why |
|---|---|---|
| 1. setup / restart | **New run:** `constant/` and `system/` come from the repo case `03_case/coarse_mesh_slip_of8` (current settings). Only `0/` (ZND fields) and `constant/polyMesh` come from `$SCRATCH/ozone_detonation/init_case`. Then `0/Cx`, `0/Cy` are deleted. **Restart:** if the marker file `.decomposed_ok` exists, keep everything. | Taking settings from the repo makes later decisions apply (see Problem 4). `Cx`/`Cy` are only inputs to the ZND scripts. They were written by OpenFOAM 12, and OpenFOAM 8 refuses them (see "Problems" below). |
| run settings | `endTime` and `writeInterval` are set with `sed` on the run copy | The case in the repo is never edited |
| 2. decompose | `decomposePar` with `simple`, `(16 NY 1)` with NY = ranks/16. 96 ranks gives `(16 6 1)`, about 62 × 20 cells per rank | Stanford used `simple (16 8 1)` with 128 ranks; this uses the same method with fewer pieces. A marker file is written on success. |
| 3. solver | `ibrun detonationFoam_V2.0 -parallel` with `timeout` set to 4 min before the Slurm limit | `ibrun` is TACC's MPI launcher. The time guard lets the summary always run and the job end cleanly. |
| 4. summary | grep the log for setup lines, step count, cells, p/T range, errors, saved times | One place to check health |
| 5. optional | `reconstructPar -latestTime` | Merge the 96 pieces into one field for plotting |
| 6. save | copy logs and dictionaries to `$WORK/ozone_detonation/runs/<RUN_NAME>` | `$SCRATCH` is purged after 10 days |

**Restart:** `controlDict` has `startFrom latestTime`, so the solver continues from the newest time directory in `processor*/`. Resubmit with a larger `END_TIME`. Only the times written every `writeInterval` survive a stop. Everything after the last write is recomputed.

## Smoke test result: job 3730997 (2026-11-17)
**Setup:** `skx-dev`, 2 nodes × 48 = 96 MPI ranks, 30 min limit. Wall time 26:01, so **about 0.9 SU**. The failed first try (job 3730993) used 21 s.

### Software check: PASSED
| Check | Evidence from `log.detonationFoam.3730997` |
|---|---|
| Runs in parallel on 96 ranks | `nProcs : 96` |
| Inviscid physics as chosen | `solverType = Euler` |
| FFCM2 read | `StandardChemistryModel: Number of species = 9 and reactions = 27` |
| DLBFoam load-balanced chemistry active | `method loadBalanced;`, `Selecting ODE solver seulex` |
| AMR works in parallel | `Selecting dynamicFvMesh dynamicRefineFvMesh2D`; cells grew from 120 000 to about 199 500. ⚠️ **It refined to level 3, not the chosen 2** (Problem 4) |
| Many steps | **1819 steps** (t = 1.819 µs at 1 ns each). Stopped by our time guard (exit 124) |
| No crash | 0 FATAL / floating-point exception / NaN lines. FPE trapping was on. The MPI "BAD TERMINATION" banners all say `KILLED BY SIGNAL: 15` (96 ranks), which is the TERM signal from our time guard, not a crash. |
| Output written | `processor*/0, 5e-07, 1e-06, 1.5e-06`, each with p, T, U, rho, 9 species, `maxp`, `cellLevel`, `Qdot` |
| Speed | about **0.82 s per step** with about 200 k cells on 96 cores (1483 s for 1819 steps), at fixed 1 ns. The solver's Courant number was about 0.03 (finest cells 0.0625 mm) |

### Physics: NOT yet validated
These are only observations:
- **Max T** rises slowly, from 2691 to 2809 K.
- **Max p** rises from the ZND spike of 174.5 kPa to about 450 kPa by 1 µs, then stays roughly flat (446–466 kPa).

| Steps | 1 | 401 | 801 | 1001 | 1401 | 1801 |
|---|---|---|---|---|---|---|
| max p (kPa) | 174.5 | 228 | 401 | 466 | 460 | 445 |

  Pressures above the 1D spike are expected once the curved front sets up transverse waves and triple points. 1.8 µs is far too short to judge: the front has moved only about 3 mm, and one detonation cell is several mm long.
- **The propagation test is the next step:** track the leading-shock position over at least about 20 µs, compare the speed with D_CJ = 1616 m/s, and check the `maxp` record for cellular structure.

### Cost outlook (measured, not guessed)
> **Superseded:** after this test the user chose Courant number 0.1 (`03_case/CHANGES.md` #11), and the AMR level is now really 2. Both make steps larger. New costs come from the next run.

At about 0.82 s/step on 2 nodes, the original `endTime = 2e-4` (200 000 steps of 1 ns) would take about **46 h on 2 nodes, or about 90 SU**, and longer if AMR adds cells. Options to discuss before any long run:
- a shorter end time
- more nodes (needs approval; scaling not yet measured)
- `adjustTimeStep yes` with `maxCo 0.2`. The current 1 ns step is far below the stability limit, but changing it departs from Stanford's setup.

## Smoke test 2: job 3731474 (2026-11-17), with AMR level 2 and Courant number 0.1
Run with `sbatch --export=ALL,RUN_NAME=smoke2 smoke.slurm`: a fresh run from the ZND fields with the current repo settings. Setup: `skx-dev`, 2 nodes, 96 ranks. Wall time 4:06, so **about 0.14 SU**.

### Software check: PASSED
| Check | Evidence |
|---|---|
| Settings really used | job output: `adjustTimeStep yes`, `maxCo 0.1`, `maxRefinement 2`, `solverType Euler` |
| AMR level ≤ 2 | `cellLevel` at 2 µs: levels 0/1/2 = 5182 / 803 / 33876 cells, **none at level 3** |
| Reached end time | `Time = 2e-06` after **357 steps**; solver exit code 0 (normal end) |
| No crash | 0 FATAL / FPE / NaN lines |
| Output | `processor*/0, 5e-07, 1e-06, 1.5e-06, 2e-06` |
| Speed | 180 s for 357 steps = **0.5 s/step**, about 152 k cells. That is **about 90 s of wall time per simulated µs**, about 7× faster than smoke test 1 |

### How the Courant number behaves
`Co` is the solver's convective Courant number (`03_case/CHANGES.md` #11). Out of 357 steps:
- **Most steps sit at 0.09–0.10**, with the time step around 7–9 ns.
- **Once every 10 steps (`refineInterval 10`) it jumps for one step** to about 0.15–0.25 (32 steps > 0.15). Then the solver cuts Δt to about 3 ns and ramps back up over about 8 steps.
- **One step reached Co = 0.87** (t = 0.15–0.17 µs). Early on, much of the front was still on 0.5 mm cells, so Δt had grown to 19.6 ns. The next AMR update refined the front to 0.125 mm and that step ran at 4× the intended Courant number. It did not crash.

**Why this happens:** in `solverTypeEuler.H` each step runs `detoCellular.H` (choose Δt from the last Co), then `runTime++`, then `mesh.update()` (AMR), then `calculateDt.H` (measure Co). So Δt is chosen before the mesh is refined. When cells are split, the step that is already sized for the old, larger cells runs on cells half (or a quarter) the size. Part of the measured jump may also come from how fluxes are mapped onto new faces. This is the solver's design, not a setting.

**Decision (user, 2026-11-17): option A**, `maxDeltaT 9e-9` (`03_case/CHANGES.md` #12). Not yet tested in a run. The options considered were:
- `maxDeltaT` of about 9e-9 s, which keeps Δt at the level-2 value and would prevent the startup spike
- a lower `maxCo`
- a code change to measure Co after the AMR update (changes the solver; not preferred)

### Physics: NOT yet validated
- Max p is 432 kPa and max T is 2699 K at 2 µs.
- The solver prints `Leading shock location` every step (cells with p > 101 425 Pa; our vN spike is 174 kPa, so this works): **0.05475 m → 0.05819 m** over the 2 µs. That is about 1.7 km/s, but over only 3.4 mm (about 27 cells), during the start-up transient, so it is not a speed measurement.

### Cost outlook (from this test)
About 90 s per simulated µs on 2 nodes, so 2e-4 s (the original endTime) is about 5 h on 2 nodes, **about 10 SU**, if cell count and Δt stay similar.

## Propagation check: job 3731639 (2026-11-17), run `prop1`
```bash
sbatch -t 02:00:00 -J det_prop1 --export=ALL,RUN_NAME=prop1,END_TIME=1e-4,WRITE_INT=1e-6 smoke.slurm
sbatch --export=ALL,RUN_NAME=prop1,LOGJOB=3731639 analyze.slurm      # job 3732274
```
Settings: Euler, FFCM2, AMR level 2, Co 0.1, Δt ≤ 9 ns. `skx-dev`, 2 nodes, 96 ranks, 1 h 56 min, **about 3.9 SU** (plus 0.1 SU of analysis).
The first submission (3731627) was cancelled by the system (`CANCELLED by 0`) before the script started. It was resubmitted unchanged.

### Software and numerics: PASSED
- 12 408 steps to **t = 66.4 µs** (then stopped by the time guard, exit 124; all 96 ranks got signal 15). 0 FATAL / FPE / NaN.
- Δt about 7.2 ns at Co ≈ 0.1. 1043 of 10 673 steps (about 10%) had Co > 0.1, the one step after each AMR update. **Only one step had Co > 0.3 (max 0.39)**, versus 0.87 before the `maxDeltaT` cap.
- Cells steady at about 153 k (level 0/1/2 = 117 628 / 781 / 34 828). AMR follows the front and the cell count does not grow.
- 67 snapshots (every 1 µs), 4.8 GB in `$SCRATCH/ozone_detonation/prop1`.

### Physics: consistent with a CJ cellular detonation (not yet a full validation)
**Shock speed** (from the solver's `Leading shock location`, `results/prop1/shock_speed.png`):

| Measure | Speed | vs D_CJ = 1616 m/s |
|---|---|---|
| Line fit, 25 µs to end | **1590 m/s** | **−1.6 %** |
| Whole run, 54.75 → 158.81 mm in 66.4 µs | 1568 m/s | −3.0 % (includes start-up) |
| 2 µs windows after 25 µs | 1406–1715 m/s (std 74) | oscillates around CJ |

The speed oscillates with a period of **about 18 µs** (peaks at about 10, 28 and 46 µs), which is about 29 mm of travel. Each peak follows a triple-point collision: the front is briefly overdriven and then decays. This is the normal behaviour of a cellular detonation. A slightly sub-CJ mean (1–3 %) is common for 2D inviscid simulations at moderate resolution.

**Cellular structure** (`results/prop1/fields_final.png`, `maxp_zoom.png`, `maxp_spectra.png`):
- `maxp` shows clear **triple-point tracks** that cross and form diamond-shaped cells, with dark collision spots at the walls (x ≈ 112 mm at y = 0, x ≈ 135 mm at y = 60 mm) and inside the channel.
- At 66 µs the front has **2 triple points**, at y ≈ 22 and 52 mm, i.e. **2 cells across the 60 mm channel (cell width ≈ 30 mm)**. The transverse spectrum of log(maxp) for x = 80–154 mm peaks at **30 mm**.
- The longitudinal spectrum peaks at about 37 mm. The window is only 74 mm long, so the next possible values are 25 and 74 mm, which makes this estimate coarse. The 18 µs speed period (about 29 mm) is a second estimate of the distance between collisions.
- The p and T fields show transverse waves on the front and unburned pockets / vortices behind it (the T "mushrooms" at x ≈ 100–130 mm).

**Caveats (what this does NOT yet show):**
1. **The cell width is not independent of the initial condition.** The ZND front was a sinusoid of wavelength 30 mm (two periods in 60 mm), so 2 cells across the channel may be partly imposed by the start-up. Testing it needs a different initial perturbation (for example one period, or random noise) and a check of whether 30 mm reappears.
2. **Literature value to confirm:** this mixture and channel (2H₂+O₂+7Ar, 6.67 kPa, 298 K, 6 cm) match classic numerical studies (as I recall, Oran et al. 1998, Combust. Flame), which report about 2 cells across 6 cm (λ ≈ 3 cm). **This reference still needs to be checked** before it is cited.
3. Resolution is about 12 cells per induction length (AMR level 2). A level-3 comparison would show how much the 1.6 % speed deficit and the track sharpness depend on resolution.
4. 66 µs is only about 2 cell lengths after start-up. A longer run would show whether the pattern is stable.

## Propagation run continued to 200 µs (2026-11-17/18), run `prop1`
`prop1` was continued from its saves with the same settings (restart via `.decomposed_ok`, `END_TIME=2e-4`, `WRITE_INT=1e-6`), submitted from `$SCRATCH/ozone_detonation/logs`:

| Job | Wall limit | Time span | Steps | Max Co | Errors | Ended by |
|---|---|---|---|---|---|---|
| 3731639 | 2 h | 0 → 66.4 µs | 12 408 | 0.39 | 0 | time guard |
| 3732550 | 2 h | 66 → 145.0 µs | 13 286 | 0.33 | 0 | time guard |
| 3733283 | 1 h | 145 → 185.3 µs | 6 710 | 0.31 | 0 | time guard |
| 3734119 | 30 min | 185 → **200.0 µs** | 2 576 | 0.30 | 0 | reached endTime (exit 0) |

Each restart recomputes from the last 1 µs save. Six other submissions were cancelled by the system at 2:02 (Problem 5).
```bash
sbatch --export=ALL,RUN_NAME=prop1,LOGJOB=3731639:3732550:3733283:3734119,KEEP_SNAPSHOT=1 analyze.slurm   # job 3734187
```
Results: `results/prop1_200us/` (shock speed, fields over the whole channel, maxp zoom and spectra, `prop_summary.json`).

### Software and numerics: PASSED
- 0 FATAL / FPE / NaN in all four logs. Courant number about 0.1, max 0.39 over the whole run.
- About 150 k cells throughout (level 0/1/2 = 117 828 / 775 / 31 652 at 200 µs).
- At 200 µs: p 6.67–240 kPa, T 298–2941 K. The front is at x = 375.7 mm, still 124 mm from the outlet.

### Physics: speed matches CJ; cellular pattern still evolving
| Measure | Speed | vs D_CJ = 1616 m/s |
|---|---|---|
| Line fit, 25 → 200 µs | **1615 m/s** | **−0.03 %** |
| Line fit, last 100 µs | 1622 m/s | +0.4 % |
| Whole run, 54.75 → 375.69 mm | 1605 m/s | −0.7 % (includes start-up) |
| 2 µs windows after 25 µs | 1406–1726 m/s (std 54) | oscillates around CJ |

- **Speed:** the −1.6 % found at 66 µs was the start-up. Over the longer record the mean speed equals D_CJ. After about 60 µs the oscillations are smaller (about 1540–1725 m/s).
- **Cells (`maxp`):** triple-point tracks are visible over the whole 80–370 mm region. Downstream of about 150 mm, the pattern changes from the regular start-up cells (2 across, 30 mm) to **larger, less regular diamonds**. The collision points along the channel centre are about 80–90 mm apart (x ≈ 183, 270, 343 mm).
- **Spectra (80–370 mm):** across the channel, 30 mm (relative power 1.0) and 60 mm (0.81); along the channel, peak at 48 mm. The 60 mm and 48 mm contributions come from the later, larger cells.
- **Reading:** the imposed 30 mm cells did not persist unchanged. The structure is moving towards fewer, larger cells, possibly one cell across the 60 mm channel. That supports caveat 1 above: the 30 mm at 66 µs was at least partly imposed by the initial sinusoid. **The natural cell width is not settled.** It would need a longer domain, a different initial perturbation, and/or higher resolution. The literature value (caveat 2) still has to be checked.

## Continuation to 475 mm: job 3738975 (2026-11-19, submitted by the user), run `prop1`
- **Result:** restarted from 200 µs and stopped by `SW_position_limit 0.475` at t = 260.67 µs, `last Leading shock location = 0.4750625 m`. 9795 steps in 4910 s (about 2.8 SU). `FATAL/FPE/NaN lines: 0`. min/max(T) = 298 / 2961 K. Last save: 260 µs.
- **Expected end-of-run messages:** `solver exit code 255` and `BAD TERMINATION … KILLED BY SIGNAL: 9`. The solver calls `exit()` without shutting MPI down, so MPI kills the other ranks. This is not a crash; the shock-position line above shows it reached the limit.
- **Not cancelled.** This is the first job the user submitted by hand. It is one data point for the cancellation question (problem 5), not proof.
- **Analysis, job 3740049** (`05_runs/results/prop1_260us/`):
  - D = 1621 m/s, fit 25–260 µs (+0.34 % vs CJ)
  - D = 1636 m/s over the last 100 µs (+1.26 %)
  - 150 174 cells
  - The 260 µs snapshot is in `$WORK/ozone_detonation/runs/prop1/snapshot_0.00026` (3360 files, 157 MB).

## Window recycling past 0.5 m ("option B", prepared 2026-11-19; "cut and append" version 2026-11-20)
The goal is to run far enough for the cellular structure to settle, an estimated 0.5–1.0 m more. The channel stays 0.5 m long. Each **cycle** runs until the front reaches 0.475 m. Then `recycle.slurm` shifts the solution 0.30 m to the left and starts the next cycle.

| Script | What it does | Cost |
|---|---|---|
| `recycle.slurm` | **`MODE=cut` (default since 2026-11-20):** reconstructs the latest save of `SRC_RUN` (with its refinement data), keeps the refined cells at x ≥ `SHIFT` exactly, shifts them left, drops the rest and appends fresh 0.5 mm cells (`recycle_fields.py cut`), then checks, `checkMesh` and `decomposePar`. See "Cut and append" below.<br>**`MODE=average`** (the first version, job 3740666): 1. reconstructs the latest save; 2. copies and shifts it (`shift`); 3. creates `NEW_RUN` on the 120 000-cell base mesh with fresh gas (the fresh-gas state is read from the cells ahead of the front and checked to be uniform); 4. averages the shifted cells onto the base cells (`map`); 5. checks, `decomposePar`, `.decomposed_ok`. | 1 node, ≤ 30 min, ≤ 0.5 SU |
| `cycle_run.slurm` | `smoke.slurm` with `SW_LIMIT=0.475`, `WRITE_INT=1e-6`. It refuses a folder without `.decomposed_ok`, because `smoke.slurm` would otherwise restart it from the ZND state at t = 0. Resubmit the same command until the cycle reaches 0.475 m. | 2 nodes, 2 h, ≤ 4 SU per job; about 4.5 h (≈ 9 SU) per cycle |
| `recycle_fields.py` | Plain-Python helper: `shift`, `ambient`, `target`, `map`, `cut`, `check` | — |

**Chain:** `prop1` (to 0.475 m) → recycle → `prop1_cycle1` → recycle → `prop1_cycle2` → …
- **Naming:** `cycleN` means the N-th 0.30 m window of option B. It is not option C1 or C2 (a longer domain), which was not chosen.
- **Lab position = domain position + OFFSET.** OFFSET is 0.30 m after the first shift and adds 0.30 m each cycle. It is stored in `<run>/recycle_info.txt`.
- **Soot foil:** `maxp` is copied with the shift, so the kept 0.20 m carries its record into the next cycle. The full foil is the cycles placed at their offsets.

**What a recycle does to the solution** (recorded as change #13 in `03_case/CHANGES.md`):
- **The front is put onto the coarse grid.** Since job 3740579 this is done by `recycle_fields.py map`, not OpenFOAM's `mapFields`.
  - After a shift of exactly 600 base cells, every 0.5 mm base cell holds exactly 1, 4 or 16 shifted cells (AMR level 0, 1 or 2).
  - The script reads every cell's rectangle from the mesh files and averages p, T, U and the mass fractions over the cells inside each base cell, weighted by area. The averages are exact and the mass fractions still sum to 1. `maxp` takes the **maximum** instead, so the soot-foil tracks are not faded.
  - A shift that is not a whole number of base cells is rejected.
- **The fine detail is lost.** The 0.125 mm level-2 detail at the front is reduced to 0.5 mm for the first steps, until the adaptive mesh refinement (AMR) rebuilds the fine cells. Triple points and transverse waves are weakened.
- **The burned gas is cut.** Only about 0.175 m of burned gas is kept behind the front. The left boundary is `zeroGradient`, as before.
- **Recovery is not yet known.** In cycle 1, compare the collision spacing and the maxp peaks before the recycle (prop1, 400–475 mm) with those after it.
- **Cells not covered by the shifted solution keep the fresh gas.** `check` verifies that every cell beyond 0.5 − SHIFT is still fresh gas. It reads cell positions from the mesh rather than assuming a cell order.
- **`rho` is not mapped.** The solver computes it from the thermodynamic state (`IOobject::NO_READ`), and `rhoU`/`rhoE` likewise.

**Checks in `recycle_fields.py check`** (any failure stops the job before `.decomposed_ok`):
- all values are finite
- the mass fractions sum to 1 within 1e-6, and none are negative
- the cells beyond 0.5 − SHIFT are unchanged fresh gas
- the leading shock (the solver's own test, p > 101 425 Pa) is between 0.5 − SHIFT − 0.05 m and 0.5 − SHIFT, e.g. 0.15–0.20 m

A local test on small synthetic files (2026-11-19) passed. It also caught a wrong front position and a corrupted fresh-gas cell, both inserted on purpose.

### First recycle attempt: job 3740454 (2026-11-19, submitted by the user): FAILED at a safety check, nothing created; fixed
`SRC_RUN=prop1`, `NEW_RUN=prop1_cycle1`, `skx-dev`, 1 node. It ended `FAILED` after 4 min 37 s (about 0.08 SU).

**Steps that worked:**
- **[1] reconstruct:** the 260 µs save was joined into one mesh, `nCells:150174`. That matches the 150 174 cells in the analysis.
- **[2] shift:** `shifted 303472 points by -0.3 m in x: x now -0.300000 .. 0.200000 m`. This is the expected range: the old 0–0.5 m became −0.3–0.2 m.

**Where it stopped:**
- The check that reads the fresh-gas state stopped the job:
  ```
  ERROR: fresh gas is not uniform in p: 6670.48609244 vs 6670.00000052
  ```
- **Cause: the script's test, not the simulation.** It counted any cell within 0.5 Pa of the lowest pressure as "fresh gas". That band also caught at least one cell at 6670.49 Pa. That cell's pressure is 7×10⁻⁵ above ambient, most likely right at the foot of the smeared numerical shock. The lowest pressure itself is 6670.00000052 Pa, not exactly 6670, which suggests round-off-level differences in the fresh gas.
- The check was meant to stop the job when the fresh gas is unclear. It did that, but its selection band was too wide.

**State afterwards:**
- `prop1` is unchanged, apart from the reconstructed 260 µs files (it had these already).
- No `prop1_cycle1` folder was created. The failure came before step [3], so nothing can be run by mistake.
- The temporary `prop1_cycle1_mapsource` is left over. A rerun deletes it first.

**Fix (2026-11-19), in `recycle_fields.py ambient`:**
- **Narrower selection:** fresh-gas cells are those within 10⁻³ Pa and 10⁻³ K of the minimum, instead of 0.5. Cells up to 100 Pa above are counted as "shock foot" and reported.
- **Tolerance:** uniformity is required to 10⁻⁶ relative, instead of 10⁻⁹. The fresh-gas value is the average of the selected cells.
- **Rounding:** the average is rounded to 12 significant digits, the OpenFOAM `writePrecision`. Without this, the "cells beyond the copied region are unchanged" check would fail after the values are written and read back. That check now also uses a 10⁻⁹ relative tolerance.
- **Logging:** the job log lists every fresh-gas value with its spread.
- **Local test:** synthetic data reproduced this failure (one cell at 6670.486 Pa, the others 6670.0000003–6670.0000005 Pa). It now passes, with 1 cell left out as shock foot.
- **Next:** rsync, then resubmit the same command.

### Second recycle attempt: job 3740503 (2026-11-19): FAILED at the same check, on U; fixed
- It ran for 39 s. Steps [1] and [2] were as before.
- **The new selection works:** `fresh-gas cells: 14196 … left out as shock foot (up to 100 Pa above): 1469`, and p = 6670.00001 Pa (spread 9.95e-04 Pa), T = 298.0000002 K (spread 1.6e-05 K).
- **It then stopped at U:**
  ```
  ERROR: fresh gas is not uniform in U: values -3.13274157528e-11 .. 3.3488050206e-05
  ```
- **Cause:** the fresh gas carries acoustic noise at round-off level. The size fits: a pressure ripple of 10⁻³ Pa gives u = p′/(ρc) ≈ 10⁻³ / (0.08 × 330) ≈ 4×10⁻⁵ m/s. The test allowed only 10⁻⁶ relative to max(1, |U|), and U is zero, so it allowed 10⁻⁶ m/s.
- **Fix:** each quantity now has an allowed spread on its own physical scale:

  | Quantity | Allowed spread |
  |---|---|
  | p | 10⁻⁶ × p (0.0067 Pa) |
  | T | 10⁻⁶ × T (0.0003 K) |
  | U | 10⁻³ m/s (3×10⁻⁶ of the sound speed) |
  | maxp | 10⁻⁴ × p (0.67 Pa; only used for the soot foil) |
  | mass fractions | 10⁻⁶ |

- **Logging:** every quantity is printed with its spread, its allowed spread and ok / TOO LARGE, and all failures are listed at once.
- **Local test:** this job's U noise now passes, and a real H2 difference of 10⁻³ still fails.
- **About the averaged U:** the fresh gas written ahead of the front is the average, about 10⁻⁵ m/s. That is the same noise level, not a flow.

### Third recycle attempt: job 3740579 (2026-11-19): fresh-gas check passed; OpenFOAM `mapFields` far too slow; replaced
- **Steps [1]–[3] worked.** All 13 fresh-gas quantities were "ok". The mass fractions are H2 0.01277, O2 0.1014, AR 0.8859, which is exactly 2H₂ + O₂ + 7Ar.
- **Step [4] stalled.** `mapFields` printed `Source mesh size: 150174  Target mesh size: 120000` at 16:11:55 and then searched cells at 100 % CPU (266 MB) for over 15 min. The job's 30 min limit stopped it.
- **Likely cause:** `meshToMesh0` falls back to a slow whole-mesh search whenever its quick containment test fails at the nearest cell. That fallback is triggered for "boundary" cells, and in a 2D mesh every cell touches the empty front/back patch. Also, after the shift the base-cell centres sit exactly on corners of the level-2 cells, where the quick test is unreliable.
- **Replacement:** `recycle_fields.py map`, described above.
- **Local test:** a synthetic mesh with levels 0, 1 and 2 and the same file formats, including a 5-point face with a hanging node.
  - Linear p, T, U fields were averaged exactly: the largest error was 3×10⁻¹¹.
  - maxp equalled the maximum of the sub-cells.
  - A 0.31 m shift was rejected.

### Fourth recycle attempt: job 3740666 (2026-11-19): SUCCEEDED, `prop1_cycle1` ready
It took 1 min 24 s (about 0.02 SU). The fresh-gas values match job 3740579.

**Step [4], map:**
```
source cells: 150174 (72000 shifted out of the domain); base cells filled: 48000 of 120000;
source cells per base cell: {1: 45840, 4: 124, 7: 3, 10: 113, 13: 11, 16: 1909}
```
- **72 000 cells shifted out** = 600 columns × 120 rows, the old 0–0.3 m. All were unrefined.
- **48 000 cells filled** = 400 × 120, the new 0–0.2 m.
- **The counts add up:** 72 000 + 45 840 + 4·124 + 7·3 + 10·113 + 13·11 + 16·1909 = 150 174, every source cell.
- **7, 10 and 13** are base cells refined in part: for example, 13 = one level-1 cell plus 12 level-2 cells. The coverage check confirms they are completely filled.

**Checks:**
- **Mass fractions:** max |ΣY − 1| = 6.3e-13.
- **Cells beyond 0.2 m:** 72 000, all unchanged fresh gas.
- **Leading shock:** x = 0.17375 m in the domain = **0.47375 m lab**. That is consistent with the 260 µs save: 0.4751 m at 260.67 µs minus about 1 mm. The 0.5 mm base cell puts the centre at …375.
- **Burned gas kept:** 0.174 m behind the front. All 29 640 cells more than 50 mm behind the front are burned (hotter than fresh gas + 100 K).
- **Peak values:** max p = 224 kPa (229 kPa before; averaging lowers the peak), max T = 2961 K, max maxp = 295 kPa, min T = 298 K.

**Step [5], decompose:** simple (16 6 1) = 96 pieces, at most 1260 cells each (0.8 % above the average of 1250). Each processor folder holds the 13 fields at 0.00026.

**Folder:** `.decomposed_ok` was written, the temporary `prop1_cycle1_mapsource` was removed, and `recycle_info.txt` (OFFSET = 0.3) and `log.decomposePar` were copied to `$WORK/ozone_detonation/runs/prop1_cycle1/`.

**Not yet known:** whether the solver runs cleanly from this state, and how fast the front recovers. That is the first `cycle_run.slurm` job.

**Superseded (2026-11-20):** the user chose "cut and append" (below), which keeps the front unaveraged. This averaged folder was not run. Rename it to `prop1_cycle1_avg` before making the new `prop1_cycle1`; it can serve as a comparison.

### Cut and append (`MODE=cut`, written 2026-11-20, not yet run on Stampede3)
**Idea (the user's):** as the front moves right, the cells far behind it have coarsened back to 0.5 mm. So instead of averaging the whole solution onto a new mesh, keep the solver's own mesh and values from x = SHIFT onward unchanged, drop the burned gas at x < SHIFT, and add SHIFT m of fresh 0.5 mm cells ahead of the front.

**What was checked before writing it** (read-only, on Stampede3):
- The solver's refinement code (`dynamicMesh2D/.../hexRef82D.C`) reads `cellLevel`, `pointLevel` and `refinementHistory` from the mesh folder at start-up. It stops with a fatal error if their sizes do not match the mesh, and it checks the refinement levels and the mesh for consistency. If `cellLevel` were lost, the 0.125 mm cells would count as base cells and be refined twice more, to 0.03 mm.
- OpenFOAM 8's `reconstructPar` and `decomposePar` carry all three files (`hexRef8Data`). The 260 µs reconstruction of `prop1` has them: `0.00026/polyMesh/{cellLevel,pointLevel,refinementHistory}`, 150 174 cells, 42 392 split-cell entries.
- So only the cut itself needs new code. Reconstructing and decomposing are standard steps.

**`recycle_fields.py cut`:**
- Works on the reconstructed source mesh (`polyMesh` files), which it only reads.
- Keeps every cell with x ≥ SHIFT, with its values, `cellLevel`, the `pointLevel` of its points and its refinement tree. Each tree lies inside one base cell, so a tree is kept or dropped whole. The trees are renumbered.
- Faces between kept and dropped cells become the new `inlet` patch, turned to point outward where needed.
- The old outlet column becomes the joint to SHIFT/0.5 mm × 120 new base cells (level 0, no refinement history), filled with the fresh-gas state from `ambient`/`target`. It requires the outlet column to be plain base cells; refinement reaching the outlet stops the job.
- Writes the new mesh to `NEW_RUN/constant/polyMesh` and the fields to `NEW_RUN/<time>`. Internal faces are put in the order OpenFOAM requires.
- **Self-check from the written files:**
  - every kept cell is exactly its source cell shifted by −SHIFT
  - every new cell is the expected 0.5 mm square
  - total area = 0.5 × 0.06 m²
  - no face normal points into its owner cell
  - the kept p values are identical to the source

**Then in `recycle.slurm`:**
- `check`, as in the averaging version.
- OpenFOAM `checkMesh`. If it does not print `Mesh OK`, the source mesh is checked too, and the job only continues if the new mesh has no more failed checks than the source.
- `decomposePar`, and a check that each processor received the refinement data.
- **For inspection:**
  - The log prints a table of sample cells (leading shock cell, highest p, a level-2 cell, the cells at the cut and the joint, the first new cell): source position → new position, with p and T.
  - The job keeps the new start as a ParaView-ready OpenFOAM case: `$WORK/ozone_detonation/runs/<NEW_RUN>/start_<time>/` (`<time>/` with all 13 fields, `constant/polyMesh`, `system/controlDict`, `case.foam`). Moved +SHIFT, it must match the source save cell for cell: `compare_cut_paraview.py <source> <start> <SHIFT> <out>`, or `pv` both. (Until 2026-12-01: a VTK file, `<NEW_RUN>_start_vtk_<time>.tar.gz`, from `foamToVTK`.)

**Local test (2026-11-20, synthetic files):**
- **The mesh:** 20 × 4 base cells, with refined cells (levels 1 and 2, hanging nodes) in the dropped region, at the cut line and in the kept region.
- **Result:** all checks passed.
  - Kept: 44 cells (levels 0/1/2: 29/11/4). 51 dropped, 4 of them refined.
  - 5 inlet faces at the cut (one cut base cell is refined).
  - 19 of 24 split-cell entries kept.
  - No misplaced cells and no inward faces.
- **It correctly refused:** refinement at the outlet, and a shift that is not a whole number of base cells.
- **Not tested locally:** OpenFOAM itself (`checkMesh`, `decomposePar`, and the solver's own refinement checks). That happens in the recycle job and in the first cycle job.

**Preview on the real data, on the user's laptop (2026-11-20; no job, no SU).** The user asked for the cut to be checked locally, without running anything on Stampede3.
- **The data:** the reconstructed 260 µs save of `prop1` (mesh with refinement data plus the 13 fields, 63 MB), downloaded to `local_data/prop1_0.00026/`. The cut ran in about 5 s to `local_data/prop1_cycle1_cut/`.
- **What the cut reported:**
  ```
  source: 150174 cells; removed (x < 0.3 m): 72000 (of them refined: 0); kept: 78174, cells per refinement level {0: 45840, 1: 742, 2: 31592}
  new inlet faces at the cut: 120; appended base cells: 600 x 120 = 72000
  new mesh: nPoints:303472  nCells:150174  nFaces:602257  nInternalFaces:299567
  refinementHistory: 42392 of 42392 split-cell entries kept
  self-check: cells in the wrong place: 0; total area 0.030000000 m2 (expected 0.030000000); faces pointing into their owner: 0
  leading shock cell   source 0.473938, 0.046437 -> new 0.173937, 0.046437   p 103213.93 -> 103213.93   T 1577.52 -> 1577.52
  a level-2 cell       source 0.468063, 0.035063 -> new 0.168063, 0.035063   p 170121.55 -> 170121.55   T 2232.76 -> 2232.76
  first kept cell      source 0.300250, 0.000250 -> new 0.000250, 0.000250   p 140339.88 -> 140339.88
  first new cell                               new 0.200250, 0.030250   p 6670.00, T 298.00
  ```
  - All 72 000 dropped cells were unrefined, as expected far behind the front, so every refinement tree was kept.
  - The cell, face and point counts happen to equal the source's, because 72 000 base cells were removed and 72 000 added.
- **`check`:**
  - max |ΣY − 1| = 9.7e-13
  - all 72 000 cells beyond 0.2 m are fresh gas
  - leading shock at 0.17394 m in the domain = 0.47394 m lab
  - 0.174 m of burned gas kept
  - all checks passed
- **ParaView (`05_runs/compare_cut_paraview.py`, run with `pvbatch` from ParaView 6.2.1).** It reads both cases with ParaView's OpenFOAM reader and moves the new one back by +0.30 m.
  - All 78 174 kept cells are found at the same position in the source, and the largest p difference is 0.0 Pa.
  - The 72 000 appended cells are all at 6670 Pa.
  - Images are in `results/cycle1_cut_check/`:
    - `full`: the whole channel
    - `front`: the front with its 0.125 mm cells, identical cell by cell
    - `cut`: the new inlet at lab 0.3 m
    - `end`: the old outlet followed by the appended 0.5 mm cells
- **Still to do on Stampede3:** `checkMesh`, `decomposePar`, and the solver's own refinement checks at start-up. Python and ParaView cannot do these.
- **The user approved this mesh (2026-11-20) and chose to use it directly.** The new `recycle.slurm MODE=prepared` takes the uploaded folder and does the remaining steps. It does not redo the cut.
  1. Check the upload against `MANIFEST.md5`: 22 files, i.e. 13 fields, 8 mesh files and `ambient.json`, with checksums made on the laptop.
  2. Add the case settings from the repo.
  3. Run `check` and `checkMesh`.
  4. Run `decomposePar`, and check that each processor received the refinement data.
  5. Write `recycle_info.txt` (`MODE=prepared`) and `.decomposed_ok`.

### Recycle job 3744345 (`MODE=prepared`, 2026-11-21, submitted by the user to `skx`): SUCCEEDED, `prop1_cycle1` ready
**The wait:** it was submitted Nov 20 at 17:00 and waited about 30 h. For much of that time Stampede3 started almost no jobs, even with hundreds of idle nodes. The first attempt in `skx-dev`, 3743522, was cancelled by uid 0 (problem 5). The job finally ran Nov 21 at 23:02 on c503-014 and took 1 min 43 s (about 0.03 SU).
```
22 files match MANIFEST.md5
sum of mass fractions: max |sum - 1| = 9.68e-13
cells beyond x = 0.200 m (not copied): 72000, of which not fresh gas: 0
leading shock: x = 0.17394 m in the domain = 0.47394 m lab (offset 0.3 m)
burned gas kept behind the front: 0.174 m; cells there hotter than fresh gas + 100 K: 29760 of 29760
checkMesh: cells: 150174   Mesh OK.
decomposePar: simple (16 6 1) = 96 subdomains; Max number of cells = 1858 (18.8% above average 1564)
refinement data decomposed: processor0/constant/polyMesh has cellLevel pointLevel refinementHistory
```
- **The upload arrived intact,** and the checks give the same numbers as on the laptop.
- **OpenFOAM's `checkMesh` accepts the cut mesh:** `Mesh OK`.
- **`decomposePar` carried the refinement data to the 96 processors.**
- **Load balance:** the mesh was split after refinement, so the pieces are fairly even. The largest is 18.8 % above the average. During `prop1` the refinement grew after the split, onto the few processors near the front.
- **Folder:** `recycle_info.txt` has `MODE=prepared`, `OFFSET=0.3` and `JOB=3744345`, and `.decomposed_ok` is written.
- **Next:** a 30-min cycle test. The solver's own refinement checks (`hexRef82D`) run at start-up.

### Cycle test job 3747361 (2026-11-22, `skx`, 2 nodes, 30 min, submitted by the user): CRASHED at 13.9 µs; two findings, one fixed
**What worked:**
- The solver accepted the cut mesh and its refinement data at start-up. Its own `hexRef82D` checks passed.
- It ran 1809 steps, from 260.0 to 273.9 µs.
- The leading shock moved from 0.17394 to 0.19694 m (domain), about 1650 m/s.
- Max Courant number 0.32 (one step), p and T normal.
- Wall time about **65 s per µs**. That is faster than the 85 s of `prop1`, because the mesh is now split after refinement.

**Finding 1, the crash (fixed):**
```
Selected 142 split points out of a possible 8098.
[88] --> FOAM FATAL ERROR: Problem : edge has too few face neighbours:1(3313)
edge:6233 vertices:(13029 13632) coords:(0.2 0.05775 -0.01)(0.20025 0.0575 0.01)
    From function void Foam::removeFaces::setRefinement(...)   <- hexRef82D::setUnrefinement <- dynamicRefineFvMesh2D::unrefine
```
- **Where:** in the first column of the **appended** cells, at x = 0.2 m. The cell had been refined after the restart and was being coarsened again. The bad edge runs diagonally, from the back plane at one point to the front plane at another. No such edge exists in the files written by `cut`: a local check found 0 non-axis edges and 0 edges with fewer than 2 faces. So the refinement step created it.
- **Cause:** in every cell made by blockMesh or by the solver, the back face (z min) and the front face (z max) start at the same corner and run in opposite directions. This holds for all 150 174 cells of `prop1` at 260 µs. The 2D refinement relies on that pairing. The 72 000 appended cells did not follow it: their back faces started at a different corner.
- **Fix in `recycle_fields.py cut`:** the appended cells now copy blockMesh's point order exactly (read from never-refined cells of `prop1`). The self-check now also counts cells whose back and front faces are not mirrored; a new cut gives 0 of 150 174, the old one 72 000. The synthetic test passes too.

**Finding 2, a cost that is not a crash:**
- **What happened:** the cell count rose from 150 174 to about 180 300 and then stayed there. `prop1` stayed near 150 000 through all its restarts. The +30 000 cells are all in the x-strip the front moved into.
- **Cause:** the processors' `refinementHistory` files written by `decomposePar` are **empty**. Processors 5–7 have 1164–1600 refined cells, all marked "never split", with 0 split-cell entries. OpenFOAM 8's `refinementHistory::clone` keeps a family of cells only if it has 8 children (`splitCellNum[index] == 8`, the 3D case). In 2D a cell has 4 children, so every family is dropped, although `decomposePar` read all 42 392 entries.
- **Consequence:** the about 32 000 fine cells at the front at the restart can never coarsen. They stay as a trail of 0.125 mm cells in the burned gas, are cut away at the next recycle, and are rebuilt at most once per cycle.
- **Physics unchanged:** finer cells only. Cost in this test was none, at 65 s/µs.
- `prop1` never met this, because it was decomposed at t = 0, before any refinement.
- **Possible fix later, if the cost matters:** write the processors' histories with `recycle_fields.py`, using `cellProcAddressing`, plus a decomposition that keeps each base cell's children on one processor.

**State of the run:** `prop1_cycle1` on `$SCRATCH` holds saves 0.000261–0.000273 made with the faulty appended cells. It must be replaced: renamed to `prop1_cycle1_bad1`, and the fixed cut uploaded with `MODE=prepared`.

### Cycle test job 3749428 (2026-11-23, `skx`, 2 nodes, 30 min, submitted by the user), with the fixed cut: PASSED (software)
**Before it:** the folder was rebuilt from the fixed cut. The old one is `prop1_cycle1_bad1`, and recycle job 3749355 made the new one: all checks passed, `Mesh OK`. A duplicate submission, 3749356, ran in the same folder for 30 s before the user cancelled it. Afterwards the upload still matched `MANIFEST.md5`, the settings matched the repo, and the 96 processors held 150 174 cells. The first try of this test in `skx-dev`, 3749395, was cancelled at 2:02 (problem 5).
```
solver exit code 124 (124 = stopped by our time guard), wall time 1468 s
time steps completed: 2725
last Time = 0.000279040884811
last Leading shock location = 0.2053125 m
max Courant number over the run: 0.320642432082
FATAL/FPE/NaN lines: 0
```
- **The run:** 260.0 to 279.0 µs (19.0 µs) in 1426 s, about **75 s per µs**, against 85 for `prop1`.
- **The front:** 0.17394 to 0.20531 m in the domain (0.474 to 0.505 m lab). That is 31.4 mm in 19.0 µs, about **1650 m/s**.
- **It crossed the joint at x = 0.2 m, where job 3747361 crashed.** After the front passed 0.2 m, the mesh was coarsened 58 times without error. There were 214 coarsening steps in total.
- **Errors:** none. The one log line containing "floating" is the start-up notice `Enabling floating point exception trapping`. The empty last `min/max(p)` line was cut off by the time guard.
- **Cell count:** about 180 300, as expected from finding 2: the cells already fine at the restart cannot coarsen.
- **Saves:** every 1 µs, 0.000261 to 0.000279.
- **Not yet assessed:** the physics (soot foil and speed against `prop1`), which needs the full cycle.

### Cycle 1 job 3749671 (2026-11-23, `skx`, 2 nodes, 2 h, submitted by the user): RAN CLEANLY, cycle not finished yet
```
solver exit code 124 (124 = stopped by our time guard), wall time 6956 s
time steps completed: 12269
last Time = 0.000353869372927
last Leading shock location = 0.3291875 m
max Courant number over the run: 0.318674215917
Unrefined from 180630 to 180276 cells.
min/max(T) = 298.000000172, 2951.61675562
FATAL/FPE/NaN lines: 0
```
- **The run:** 279.0 to 353.9 µs (74.9 µs) in 6802 s, about **91 s per µs**. That is slower than the 75 s/µs of the 30-min test, which was mostly ahead of the old outlet.
- **The front:** 0.2053 to 0.3292 m in the domain (0.505 to 0.629 m lab). That is 123.9 mm in 74.9 µs, about **1655 m/s**, steady: every 2000 steps it moved 19.1 to 21.3 mm.
- **Errors:** none. The only match is the start-up notice `sigFpe : Enabling floating point exception trapping`. `MPI ... KILLED BY SIGNAL: 15` is the time guard stopping the solver.
- **Cell count:** about 180 300, flat (finding 2).
- **Saves:** every 1 µs, 0.000280 to 0.000353.
- **Left in cycle 1:** 0.146 m to `SW_position_limit 0.475`, about 88 µs, about 2.2 h at 91 s/µs. That is **2 more 2-h jobs**, the second stopping early. Each costs ≤ 4 SU.

### Cycle 1 jobs 3751949 and 3752279 (2026-11-23/24, `skx`, 2 nodes, submitted by the user): CYCLE 1 FINISHED
| job | time (µs) | front, domain (m) | front, lab (m) | speed | s per µs | end |
|---|---|---|---|---|---|---|
| 3751949 (2 h) | 353.9 → 425.0 | 0.3292 → 0.4476 | 0.629 → 0.748 | ~1665 m/s | 93.5 | time guard (exit 124) |
| 3752279 | 425.0 → 441.4 | 0.4476 → 0.4751 | 0.748 → 0.775 | ~1670 m/s | 96 | **`SW_position_limit` reached, exit 0**, 28.5 min |
```
last Time = 0.00044143586788
last Leading shock location = 0.4750625 m
min/max(T) = 298.000000172, 2961.70300509
FATAL/FPE/NaN lines: 0
solver exit code 0 (124 = stopped by our time guard), wall time 1709 s
```
- **All of cycle 1** (jobs 3749428, 3749671, 3751949, 3752279): 260.0 → 441.4 µs; front 0.1739 → 0.4751 m domain (0.474 → 0.775 m lab). That is 0.301 m in 181.4 µs, **about 1660 m/s, steady** through the cycle. No errors in any job. Cells stayed at about 180 k.
- **Cost:** about 4.9 node-hours of solver time ≈ 10 SU, plus 0.07 SU for the cancelled job 3751193.
- **Last save:** 0.000441 (front ≈ 0.475 m). It is in `$SCRATCH`, which is purged after 10 days, so the next recycle should run soon.
- **Not yet assessed:** the physics, i.e. the soot foil (`maxp`) of cycle 1 against `prop1`.

### Cycle 1 soot foil and speed (analysed on the laptop, 2026-11-24): the recycle did not disturb the physics
Results: `results/prop1_cycle1_441us/` (`fields_final.png`, `maxp_zoom_before/after.png`, `maxp_spectra_before/after.png`, `shock_speed.png`, `prop_summary.json`).

Because `maxp` was carried over unchanged by the cut, the final save of cycle 1 holds **both** records in one foil: lab x = 0.30–0.474 m was made by `prop1` *before* the recycle, and 0.474–0.775 m was made in cycle 1 *after* it. Comparing the two regions:

| | before (lab 300–474 mm, `prop1`) | after (lab 550–770 mm, cycle 1) |
|---|---|---|
| strongest transverse wavelength of log(maxp) | **30 mm** (then 60, 20) | **30 mm** (then 20, 60) |
| strongest longitudinal wavelengths | **58, 43.5 mm** | **55, 44 mm** |
| wall collisions at y = 0 | x ≈ 350, 437 mm (87 mm apart) | x ≈ 595, 680 mm (85 mm apart) |

- **The foil is continuous across the joint** (lab 474 mm, the front position at the recycle) and across the old outlet (lab 500 mm). There is no seam, kink or gap in the triple-point tracks (`fields_final.png`).
- **Same cells:** 2 cells across the 60 mm channel, about 85 mm long, as in `prop1` (this README, "Cellular structure": 80–90 mm collision spacing). If anything, the pattern after the recycle is more regular.
- **Speed:** 1660 m/s over 260–441 µs (linear fit), **2.7 % above D_CJ = 1616 m/s**. It oscillates between 1610 and 1718 m/s with a period of about 15 µs, the cell cycle, with no drift and no jump at the restart.
- **Whole foil, 0–0.775 m lab** (`sootfoil_lab_0_to_775mm.png`, ParaView): `prop1` at 260 µs for x < 0.30 m, then cycle 1 at 441.4 µs moved back +0.30 m. Red lines: 0.30 m, where the picture switches from `prop1` data to cycle-1 data (identical there), and 0.474 m, the front at the recycle.
- **Every field on the same strip** (`strips/strip_<field>.png`: maxp, T, p, Ux, and the 9 mass fractions): `prop1` at 260 µs for x < 0.30 m joined with cycle 1 at 441.4 µs from 0.30 m (ParaView `AppendDatasets`, so the colour drop-down switches the whole strip). Only `maxp` (a history) is continuous in time; the other fields are snapshots of two different times on either side of 0.30 m. Data: the 441 µs save with all fields, 139 MB, in `local_data/prop1_cycle1_0.000441/`.
- **Streaks in the velocity between lab 0.30 and 0.474 m (found by the user in |U|, 2026-11-24): inflow through the left boundary, not a recycle error.**
  - The left boundary (`inlet`) has `zeroGradient` for U, p and T in both `prop1` and cycle 1 (Stanford set-up, unchanged). It acts as an open inflow: burned gas enters at the speed of the first cell column, about **950 m/s**, with its T and p.
  - In 181 µs that gas travels 950 × 181 µs ≈ 0.17 m, so at 441 µs lab 0.30–0.47 m is gas that entered through the boundary. y-averaged values there are flat along x: Ux = 947–950 m/s, T = 2900–2903 K, p = 140–142 kPa from 0.3005 to 0.48 m.
  - `zeroGradient` copies the first column's **y-profile**, so that profile is stretched along x. At the cut, lab 0.28–0.31 m held the remains of the start-up (the blob at 0.28 m: Ux spread across y 66–105 m/s, against 6–9 m/s at 0–0.26 m). That spread became the streaks (spread about 80 m/s along the whole band). In Euler flow nothing damps such parallel shear layers except numerical diffusion.
  - The same happens in `prop1`: lab 0–0.247 m at 260 µs is gas that entered at x = 0 (950 × 260 µs). There the copied profile was uniform, so it shows no streaks. The blob at 0.28 m is start-up gas that was at x ≈ 0.03 m at t = 0, carried along at 950 m/s.
  - **Effect on the front:** none seen. The band moves at 950 m/s, the front at 1660 m/s, so the gap grows; the soot foil and speed after the recycle match `prop1` (above).
  - **Next cycle:** the cut at lab 0.60 m lies where the y-spread is only 16–18 m/s, so the copied profile, and its streaks, will be about 5 times weaker.

- **Conclusion:** the cut-and-append recycle preserved the detonation's cellular structure and speed. This is the physical check that was missing; cycle 2 can proceed.

**How it was done, without a Stampede3 job:**
1. Download the last save (77 MB): `processor*/0.000441/{maxp,p,T,cellLevel,polyMesh}`, `processor*/constant`, `system`, and only the `Time =` / `Leading shock location` lines of the solver logs, into `local_data/prop1_cycle1_0.000441/` (not in git); `touch case.foam`.
2. `pvpython 05_runs/export_cells_paraview.py local_data/prop1_cycle1_0.000441 0.000441 local_data/prop1_cycle1_0.000441/cells_0.000441`
   - ParaView reads the 96 processor pieces directly, so no `reconstructPar` is needed. It wrote 180 315 cells, the same count as on Stampede3.
3. `MPLBACKEND=Agg OFFSET=0.3 REGIONS="before:0.30:0.474,after:0.55:0.77" pvpython 05_runs/analyze_prop.py <logs, comma-separated> <cells dir> <out dir>`
   - `pvpython` is ParaView's Python (`/Applications/ParaView-6.2.1.app/Contents/bin/pvpython`), which has numpy, scipy and matplotlib.
   - `OFFSET` and `REGIONS` are new, optional settings in `analyze_prop.py`. Unset, the script behaves as before. With them, plots use lab positions and each named region gets its own spectra and zoom. `analyze.slurm` passes them on with `sbatch --export=ALL,...,OFFSET=0.3,REGIONS=...`.
   - **Checked on the laptop:** the same lab region analysed from the original `prop1` data and from the shifted cycle-1 data gave the same wavelengths.

**What it changes in the physics:** only the burned gas more than about 0.175 m behind the front is dropped, as in the averaging version. The front, its fine cells and `maxp` are not altered.

**First use** (the user submits):
1. Rename the averaged folder.
2. Make `prop1_cycle1` with `MODE=cut`.
3. Run a **30-min** cycle test: `sbatch -t 00:30:00 …`, ≤ 1 SU.
   - **Pass:** the solver starts without a refinement error, the cell count stays near 150 k with no jump from over-refinement, and cells behind the front coarsen normally.
4. Then the full cycle.

## Continuation to 475 mm: how it was prepared
`prop1_to_475mm.slurm` continues `prop1` from 200 µs (shock at 375.7 mm) until the leading shock reaches x = 0.475 m. It sets `RUN_NAME=prop1`, `WRITE_INT=1e-6`, `END_TIME=3e-4` (backstop) and `SW_LIMIT=0.475`, then runs `smoke.slurm`.
- **`SW_LIMIT` is new in `smoke.slurm`.** It sets `SW_position_limit` in the run copy of `constant/solverTypeProperties`. This is detonationFoam's own stop criterion: in `detonationFoam_V2.0.C`, `if (SW_position >= SW_position_limit) exit(EXIT_SUCCESS);`. It only ends the run and doesn't change the equations; the repository case keeps 1.0. The solver exits without a final save, so the last save is the previous 1 µs one.
- **Restore before running.** If the run folder has no `.decomposed_ok` (purged `$SCRATCH`), the wrapper first restores `$WORK/ozone_detonation/runs/prop1/snapshot_0.0002`. Without that, `smoke.slurm` would restart from t = 0.
- **The user submits it.** This tests whether the cancellations are related to jobs being submitted through the AI tool. See `docs/GUIDE.md` part 9.
- **Estimate:** about 62 µs of simulated time, about 90 min on 2 nodes, at most 4 SU (one 2 h `skx-dev` job).

### Analysis scripts
- `analyze.slurm` (1 node, ≤ 20 min, about 0.05 SU): `reconstructParMesh` (needed because AMR changed the mesh; the first try, job 3732270, failed in `reconstructPar` with `cannot find file ".../pointProcAddressing"`), then `reconstructPar` of maxp/p/T/cellLevel, then OpenFOAM 12 cell centres, then `analyze_prop.py`.
- `analyze_prop.py`: shock x(t) and D(t) from the solver log; maxp/p/T maps on a 0.125 mm grid; spectra of log(maxp) for the cell size; `prop_summary.json`. Optional `OFFSET` (lab = domain + OFFSET) and `REGIONS="name:x0:x1,..."` (lab m, separate spectra per region) for recycled runs.
- **Whole simulated length in ParaView:** `pv strip` joins `local_data/prop1_0.00026` (x < 0.30 m) and `local_data/prop1_cycle1_0.000441` (moved back +0.30 m) on the fly; checked 2026-12-01 to be identical to the earlier `results/prop1_cycle1_441us/paraview/strip_lab_0_800mm.vtu` (same 252 315 cells, every field value equal). The `.vtu` and the scripts of the VTK route are kept but retired: `old_scripts/` (`to_vtk.slurm`, `paraview_maxp.py`, `export_strip_paraview.py`, `paraview_prop1_final.py`).
- `export_cells_paraview.py` (laptop, `pvpython`): reads a decomposed run with ParaView and writes Ccx/Ccy/maxp/p/T/cellLevel for `analyze_prop.py`, replacing steps [1]–[2] of `analyze.slurm`.

## Problems found and fixed
1. **`decomposePar` stopped on `0/Cy`** (job 3730993): `FOAM FATAL IO ERROR: keyword version is undefined in dictionary ".../0/Cy"`. The file was written by OpenFOAM 12, whose header omits `version`. **Fix:** the run copy deletes `0/Cx` and `0/Cy`, which the solver never reads.
2. **A failed setup left empty `processor*` folders,** which the first version of the script would have taken for a restart. **Fix:** restart only when the `.decomposed_ok` marker exists, otherwise rebuild the run directory.
3. **Summary false alarms:** the FPE banner `sigFpe : Enabling floating point exception trapping` was counted as an error, and every per-processor line of `decomposePar` was printed. **Fix:** tighter greps, plus a count of MPI kill signals (15 = our guard).

4. **The smoke test ran with `maxRefinement 3`** (80 272 level-3 cells at 1.5 µs) although the user had chosen 2. **Cause:** the script copied all dictionaries from `init_case`, which was built (2026-11-16 14:27 CST) before the AMR change was committed (14:37 CST). **Fix:** new runs take `constant/` and `system/` from the repo case and only `0/` and the mesh from `init_case`. The job output now prints `maxRefinement`, `solverType`, `adjustTimeStep` and `maxCo`. The smoke run directory is therefore not continued.
5. **Jobs `CANCELLED by 0` at 2:01–2:02 after starting, with no output file and no recorded reason.** Unresolved; looks like a system-side problem. Facts (2026-11-17, all `skx-dev`, 2 nodes):

   | Job | Wall limit | Nodes | Submitted from | Result |
   |---|---|---|---|---|
   | 3730997, 3731474 | 30 min | various | `$HOME` | ran |
   | 3731627 | 2 h | c454-[002-003] | `$HOME` | cancelled at 2:01 |
   | 3731639 | 2 h | c454-[002-003] | `$HOME` | ran 1:56 |
   | 3732530 | 2 h | c454-[003,012] | `$HOME` | cancelled at 2:02 |
   | 3732539 | 2 h | c454-002, c455-014 | `$HOME` | cancelled at 2:01 |
   | 3732550 | 2 h | c454-[003,081] | `$SCRATCH` | ran 1:56 |
   | 3732551 | 2 h | c454-[021,032] | `$SCRATCH` | cancelled at 2:02 |
   | 3732983 | 2 h | c454-021, c455-014 | `$SCRATCH` | cancelled at 2:02 |
   | 3733283 | 1 h | c455-[042-043] | `$SCRATCH` | ran 0:56 (145 → 185 µs) |
   | 3733284 | 1 h | c454-101, c455-013 | `$SCRATCH` | cancelled at 2:02 |
   | 3734119 | 30 min | (2 nodes) | `$SCRATCH` | ran 0:22 (185 → 200 µs) |
   | 3734177 | 20 min, **1 node** (analysis) | (1 node) | `$SCRATCH` | cancelled at 2:02 |
   | 3734187 | 20 min, 1 node (analysis) | (1 node) | `$SCRATCH` | ran |
   | 3743522 (2026-11-20, user-submitted) | 30 min, 1 node (recycle, `MODE=prepared`) | c454-022 | `$SCRATCH` | cancelled at 2:03, no log; uploaded `prop1_cycle1` untouched |
   | 3749319 (2026-11-23, user-submitted) | 30 min, 1 node (recycle, `MODE=prepared`) | `skx-dev` | `$SCRATCH` | started at once, cancelled at 2:02, no log; folder untouched |
   | 3749395 (2026-11-23, user-submitted) | 30 min, 2 nodes (cycle test) | `skx-dev` | `$SCRATCH` | cancelled at 2:02, no log; folder untouched |
   | 3751193 (2026-11-23, user-submitted) | 2 h, 2 nodes (cycle 1 continuation) | `skx`, c482-[041-042] | `$SCRATCH` | cancelled at 2:03, no log; latest save still 0.000353 |
   | 3800104 (2026-12-06, user-submitted) | 2 h, 2 nodes (`jk2020_cycle1`, first job) | `skx-dev`, c455-[014,021] | `$SCRATCH` | cancelled at 2:03, no log, no solver log; latest save still 0.000301 |

   - **2026-11-23:** the first cancellation in **`skx`** (job 3751193). So `skx` is affected too, not only `skx-dev`. Earlier `skx` jobs 3749428 and 3749671 ran normally.

   - **2026-11-20:** the first cancellation of a job **the user submitted by hand**, and of a 30-min job. So it is not caused by submitting through the AI tool, nor by the length of the job. Before it started, `skx-dev` had stalled for about 2 h: 70 idle nodes, 0 running, 76 waiting.

   - **Not a node problem:** the same nodes both ran and failed jobs.
   - **Not `$HOME`:** an earlier guess, disproved by 3732551 and 3732983.
   - **Not the 2 h limit, not the size:** 3733284 (1 h) and the 1-node 20-min analysis job 3734177 were cancelled too. 7 cancellations on 2026-11-17/18 in total; none of the 30-min solver jobs so far.
   - The batch step starts, yet the Slurm output file is never created, and `sacct` shows no reason or comment.
   - Each failure costs about 0.07 SU. Downstream `afterok` jobs then never start and must be cancelled.
   - **Next:** report to TACC (draft below). Meanwhile, a cancelled job is simply resubmitted; nothing on disk changes, because the script never starts.

   <details><summary>TACC ticket draft</summary>

   > Subject: Stampede3 skx-dev jobs cancelled by uid 0 about 2 minutes after start, no output file
   >
   > On Stampede3, several of my `skx-dev` jobs (allocation TG-MCH260175) were cancelled by uid 0 at 2:01–2:02 after they started. The batch script never ran: the Slurm output file (`-o`) is never created, and `sacct` shows `CANCELLED by 0` with no reason or comment.
   >
   > Cancelled jobs (2026-11-17/18):
   > - 3731627, 3732530, 3732539, 3732551, 3732983: 2 nodes, 2 h limit
   > - 3733284: 2 nodes, 1 h limit
   > - 3734177: 1 node, 20 min limit
   >
   > Identical resubmissions ran normally, sometimes on the same nodes: 3731639, 3732550, 3733283, 3734119 and 3734187.
   >
   > The cancelled jobs ran on various nodes, and I submitted them from both $HOME and $SCRATCH. Two of them (3732551 and 3733284) were waiting on another job (`-d afterok`). The others were submitted on their own.
   >
   > Is there a known launch or prolog problem, or a policy that would cancel these jobs? Is there anything I should change in how I submit them?
   >
   > Thank you.
   </details>

## Where things are
- Run: `$SCRATCH/ozone_detonation/smoke/` (342 MB; purged after 10 days)
- Logs and dictionaries: `$WORK/ozone_detonation/runs/<run>/`
- **Kept snapshot of `prop1` at 66.4 µs:** `$WORK/ozone_detonation/runs/prop1/snapshot_6.6e-05/` (94 MB). It holds `processor*/6.6e-05` (all fields, 96 pieces; 3360 files, checked equal to the source), `constant/`, `system/`, `.decomposed_ok`, the solver log, and the reconstructed `6.6e-05/` (maxp, p, T, cellLevel, cell centres). To restart from it: copy the folder to `$SCRATCH/ozone_detonation/prop1` and resubmit `smoke.slurm` with `RUN_NAME=prop1` and a later `END_TIME`.
- **Kept snapshot of `prop1` at 200 µs:** `$WORK/ozone_detonation/runs/prop1/snapshot_0.0002/` (95 MB; 3360 processor files, count checked equal to the source by `analyze.slurm` `KEEP_SNAPSHOT=1`). Same contents as above, plus all four solver logs. Analysis: `$WORK/ozone_detonation/runs/prop1/analysis_0.0002/`.
- Script output: `$SCRATCH/ozone_detonation/logs/<name>_<jobid>.log` (older jobs: `~/ozone_detonation/05_runs/`; not in git)

## Run `jk2020`: paper initialization (Johnson & Kercher 2020, Sec. 5.4), plots every 0.1 m
Case `03_case/jk2020_driver_of8` (driver + primer + two hot circles at x = 0.019 m, gas at rest; initialized by
job 3776826). Written 2026-11-30, first job run 2026-11-30.

**Job 1, 3777032 (2026-11-30, 2 nodes, 2 h, 4 SU): software OK; front still speeding up, below D_CJ.**
- The run stopped at the 2 h time guard (exit 124, as planned) after 10565 steps. It reached t = 64.66 µs, with the front at
  x = 0.1083 m and saves from 0 to 64 µs. `FATAL/FPE/NaN lines: 0`, solverType Euler, 9 species / 27 reactions.
  The mesh grew to about 154k cells with AMR. Max p = 2.49e5 Pa, max T = 2513 K.
- Leading-shock position, from the solver log:

  | t (µs) | 0 | 10 | 20 | 30 | 40 | 50 | 60 | 62.5 |
  |---|---|---|---|---|---|---|---|---|
  | x (m) | 0.0213 | 0.0303 | 0.0459 | 0.0572 | 0.0727 | 0.0867 | 0.1016 | 0.1052 |

  Mean speeds: about 1430 m/s over 10–62.5 µs (0.88 D_CJ), about 1440 m/s over 40–62.5 µs, and about 1530 m/s
  over the last 10 µs (0.95 D_CJ). Between about 3 and 5 µs the front stalls at 0.0236 m, then speeds up.
  This is not yet physical validation: the speed is still rising, so we can't yet say whether it settles at
  D_CJ. The 0.1 m milestone and later jobs will show it.
- Cost update: about 101 s of wall time per µs of simulated time (estimate: 75–85). At about 1.5 mm/µs, the
  remaining 0.367 m is about 250 µs, or 4 more jobs. Total: about 5 jobs, about 20 SU (estimate: 14–16).

**Job 2, 3781063 (2026-12-01, 2 nodes, 2 h, 4 SU): software OK; front steady at about 0.92 D_CJ.**
- Restarted from 64 µs, stopped by the time guard (exit 124, as planned) after 11633 steps at t = 133.1 µs, front at
  x = 0.2102 m. `FATAL/FPE/NaN lines: 0`; about 154.5k cells; max p 2.21e5 Pa, max T 2694 K.
- Leading shock (solver log): 65 µs 0.1088 m, 80 µs 0.1308 m, 100 µs 0.1604 m, 115 µs 0.1827 m, 130 µs 0.2052 m.
  Mean 1483 m/s over 65–130 µs, 1493 m/s over 100–130 µs (−8 % vs D_CJ = 1616 m/s). Unlike job 1 the speed is no
  longer rising: it has levelled off below D_CJ. Not yet explained; the ZND-started run on the same mesh reached
  D_CJ. To look at with the 0.2 m soot foil (cell size, whether the two large start-up cells persist).
- Rate about 96 s of wall time per µs. Remaining 0.265 m at about 1.49 mm/µs = about 178 µs = 3 more jobs, total
  5 jobs, about 20 SU (as estimated after job 1).

**Job 3, 3781608 (2026-12-01, 2 nodes, 2 h, 4 SU): software OK; front speeding up again, about 0.96-0.97 D_CJ.**
- Restarted from 133 µs, stopped by the time guard (exit 124, as planned) after 13201 steps at t = 216.3 µs, front at
  x = 0.3386 m. `FATAL/FPE/NaN lines: 0`; about 150k cells; max p 2.06e5 Pa, max T 2806 K; max Courant 0.31.
- Leading shock (solver log): 133 µs 0.2101 m, 163 µs 0.2557 m, 193 µs 0.3027 m (crossed 0.3 m), 216 µs 0.3386 m.
  Mean 1548 m/s over 133-216 µs (−4.2 % vs D_CJ = 1616 m/s): 1520 m/s over 133-163 µs, 1567 m/s over 163-193 µs,
  1560 m/s over 193-216 µs. So the plateau at about 1490 m/s in job 2 did not last; the front is closing on D_CJ.
- Rate about 80 s of wall time per µs (job 2: 96). Remaining 0.137 m at about 1.56 mm/µs = about 88 µs, about
  7000 s: just more than one job, so 1-2 more jobs; total still about 5-6 jobs, about 20-24 SU.

**Job 4, 3782113 (2026-12-01, 2 nodes, 1 h 50 min, about 4 SU): run complete, front reached the 0.475 m limit.**
- Restarted from 216 µs; the solver stopped itself at t = 301.9 µs with the front at x = 0.4751 m (`SW_position_limit`
  0.475), after 13088 steps; last save 301 µs. `solver exit code 255` and `KILLED BY SIGNAL: 9` are the expected
  end-of-run messages at the limit (see "Expected end-of-run messages" above), not a crash. `FATAL/FPE/NaN lines: 0`;
  about 150k cells; max p 2.09e5 Pa, max T 2855 K; max Courant 0.31.
- Leading shock (solver log): 216 µs 0.3386 m, 236 µs 0.3701 m, 256 µs 0.4018 m (crossed 0.4 m), 276 µs 0.4336 m,
  296 µs 0.4656 m, 301 µs 0.4734 m. Mean 1586 m/s over 216-301 µs (−1.9 % vs D_CJ = 1616 m/s); 10 µs windows
  1560-1615 m/s. The speed kept rising through the run: about 1430 (job 1), 1490 (job 2), 1550 (job 3), 1590 m/s (job 4).
- Total: 4 jobs, about 16 SU. Final state only in `$SCRATCH` until copied to `$WORK`.

**Recycle to `jk2020_cycle1` (job 3786980, 2026-12-02, 1 node, 4.5 min, about 0.1 SU): done and checked.**
Command (from `$SCRATCH/ozone_detonation/logs`):
`sbatch --export=ALL,SRC_RUN=jk2020,NEW_RUN=jk2020_cycle1 ~/ozone_detonation/05_runs/recycle.slurm` (MODE=cut,
SHIFT 0.30 m, unchanged script). The script's case settings (`03_case/coarse_mesh_slip_of8`) are identical to
`jk2020_driver_of8` in `constant/` and `system/` (only `setFieldsDict`, the start-up circles, differs), so no edit
was needed. The 301 µs save was already reconstructed (with `cellLevel`, `pointLevel`, `refinementHistory`) by the
0.475 m milestone job.
- Source: `jk2020` latest save 301 µs, 150,204 cells, front at 0.4734 m. Lab offset 0 -> 0.30 m
  (`recycle_info.txt`): lab x = domain x + 0.30 m.
- Fresh gas from 14,134 cells ahead of the front, uniform within the limits: p 6670.000008 Pa, T 298.0000001 K,
  Y(H2, O2, AR) = 0.01277, 0.10136, 0.88587.
- Cut: 72,000 cells removed (x < 0.30 m, none refined), 78,204 kept (levels 0/1/2: 45,840 / 732 / 31,632), 600 x 120
  = 72,000 fresh base cells appended; total 150,204 cells; all 42,432 refinement-history entries kept. Self-check:
  0 cells in the wrong place, area 0.030000000 m2. Sample cells keep exactly their p and T (leading-shock cell
  125,819.13 Pa, 1713.27 K, at domain x 0.1734 m).
- Checks: max |sum Y - 1| = 9.4e-13; the 72,000 cells beyond x = 0.20 m are all fresh gas; leading shock (solver
  test p > 101,425 Pa) at domain 0.17344 m = lab 0.47344 m; `checks passed`; `checkMesh: Mesh OK`;
  `decomposePar` (16 6 1) = 96 pieces, at most 1683 cells (7.6 % above average), refinement data decomposed.
- **ParaView comparison (Mac, 2026-12-06):**
  `pvbatch 05_runs/compare_cut_paraview.py local_data/jk2020_x0.475m local_data/jk2020_cycle1_cut 0.30 <out dir>`
  (source = the 0.475 m milestone, which is the reconstructed 301 µs save; new = `start_0.000301` from `$WORK`, in
  `local_data/jk2020_cycle1_cut/`, open with `pv jk2020_cycle1_cut`). Result: 78,204 source cells at x > 0.30 m,
  78,204 new cells from there, all 78,204 found at the same position in the source; largest difference p 0.0 Pa,
  T 0.0 K, maxp 0.0 Pa; the 72,000 appended cells all at 6670 Pa, 298 K. The front close-up (source above, new moved
  back below, cell edges drawn) is identical cell for cell. `compare_cut_paraview.py` now also compares T and maxp
  and takes its labels from the folder names (they said prop1 before). Check images were kept off the repo.
- Next: `sbatch --export=ALL,RUN_NAME=jk2020_cycle1 ~/ozone_detonation/05_runs/cycle_run.slurm` (2 nodes, 2 h, 4 SU
  per job; resubmit until the front reaches domain 0.475 m = lab 0.775 m; about 2-3 jobs).

**`jk2020_cycle1` job 1, 3801438 (2026-12-07, 2 nodes, 2 h, 4 SU): software OK; front at D_CJ.** (Job 3800104 before it
was cancelled by the system at 2:03, known issue 5; 3800090 was cancelled by the user.)
- Restarted from the recycled start at 301 µs, stopped by the time guard (exit 124, as planned) after 12196 steps at
  t = 380.6 µs, front at domain 0.3014 m = **lab 0.6014 m**. `FATAL/FPE/NaN lines: 0`; max p 2.11e5 Pa, max T 2927 K;
  max Courant 0.31. Saves to 380 µs.
- Leading shock (solver log, domain x): 301 µs 0.1734, 321 µs 0.2057, 341 µs 0.2377, 361 µs 0.2699, 380.6 µs 0.3014 m.
  Mean **1609 m/s over 301-380.6 µs (−0.4 % vs D_CJ = 1616 m/s)**; every 10 µs window 1600-1625 m/s. No jump at the
  recycle joint (lab 0.50 m, domain 0.20 m, crossed at about 317 µs).
- About 180k cells (jk2020 ended at 150k): the extra fine cells after a recycle, as in `prop1_cycle1` (OpenFOAM 8
  `decomposePar` drops the 2D refinement history; cost only). Rate 86 s of wall time per µs (jk2020 job 4: 77).
- Remaining: domain 0.475 - 0.301 = 0.174 m, about 108 µs, about 9300 s: 2 more jobs (one full, one partial).
- On the Mac (2026-12-07): the 380 µs save as split (decomposed) case, `local_data/jk2020_cycle1_0.00038/` (159 MB:
  `processor*/{constant,0.00038}`, `constant/`, `system/`, `recycle_info.txt`, `case.foam`; no solver logs). All 4167
  files copied; test read with ParaView: 1 save at 380 µs, 180,279 cells. Open: `pv jk2020_cycle1 0.00038`.
  x in ParaView is the domain position (0-0.5 m); lab = x + 0.30 m.
- **Whole length in ParaView: `pv strip jk2020`** (2026-12-07). Same join as `pv strip` for prop1: `jk2020_x0.475m`
  (301 µs, the recycle's source) for lab x < 0.30 m, plus the newest `local_data/jk2020_cycle1_<time>` save moved
  back +0.30 m; red lines at 0.30 m (data switch) and 0.473 m (front at the recycle); the label gives both times
  and the front now (solver test p > 101,425 Pa). With the 380 µs save: 252,279 cells (72,000 + 180,279), lab
  0-0.80 m, front at 0.601 m. `paraview_strip.py` now takes `STRIP=prop1|jk2020` (the launcher passes it) and
  finds out by itself whether each folder is split; `pv strip` (prop1) is unchanged: still 252,315 cells.

**Kept snapshot of `jk2020` at 301 µs (the end of the run, the recycle's source):**
`$WORK/ozone_detonation/runs/jk2020/snapshot_0.000301/` (273 MB, copied 2026-12-06): `processor*/0.000301` and
`processor*/constant` (96 pieces), the reconstructed `0.000301/` (13 fields + polyMesh with refinement data),
`constant/`, `system/`, `.decomposed_ok`, the four solver logs, and `MANIFEST.md5`. All 4290 files md5-identical to
`$SCRATCH`. To restart from it, or redo the recycle: copy the folder to `$SCRATCH/ozone_detonation/jk2020`
(check with `md5sum -c MANIFEST.md5`) and submit as usual.

**Getting milestones onto the Mac (from 2026-12-01): only the OpenFOAM save and `prop_summary.json`** (shock speed,
cell sizes, cell counts; put inside the case folder), no PNGs; view the save with `pv`.
`milestones.slurm` still makes its plots and `prop_summary.json` in `$WORK/.../milestones/x<x>m/` on Stampede3.
```bash
cd ~/Documents/Research/repos/ozone_detonation
rsync -a stampede3:'$WORK'/ozone_detonation/runs/jk2020/milestones/x0.300m/paraview/ local_data/jk2020_x0.300m/
rsync -a stampede3:'$WORK'/ozone_detonation/runs/jk2020/milestones/x0.300m/prop_summary.json local_data/jk2020_x0.300m/
pv jk2020 0.3
```
(`results/jk2020_x0.100m/` and `results/jk2020_x0.200m/` hold the plots copied before this change.)

**Milestone x = 0.3 m (job 3782114, 2026-12-01, about 1 SU): done.** Front crossed 0.3 m at 191.3 µs; save 192 µs
(front 0.3012 m, 150k cells). ParaView data plus `prop_summary.json` in `local_data/jk2020_x0.300m/` (85 MB,
`pv jk2020 0.3`); plots only on Stampede3 (`$WORK/.../milestones/x0.300m/`).
- Speed: linear fit 25-192 µs = 1497 m/s (−7.4 % vs D_CJ); fit over the last 100 µs (92-192 µs) = 1528 m/s
  (−5.5 %; at 0.2 m the same last-100-µs fit gave 1469 m/s). The minimum 2 µs window (221 m/s) is the same as at 0.2 m,
  so it comes from early in the run, not from job 3.
- Soot foil spectra (80-296 mm): y still dominated by 30 mm (half the height); 15 mm second, slightly stronger
  (relative power 0.59, was 0.54). x: 54 mm (was 58 mm). So the two large start-up cells are still the main pattern;
  only weak signs of smaller cells. Look at `pv jk2020 0.3` to judge.
- The copy of `system/controlDict` into `paraview/` was skipped ("replaced while being copied"): run job 3782113
  started at the same time and rewrote it. All fields and the mesh were copied; the 0.2 m milestone's controlDict
  (same case) was put in its place. `milestones.slurm` now retries that copy and warns if it still fails.

**Milestone x = 0.2 m (job 3781610, 2026-12-01, about 1 SU): done.** Front crossed 0.2 m at 126.6 µs; save 127 µs
(front 0.2006 m, 157k cells). Plots in `results/jk2020_x0.200m/`; ParaView data in `local_data/jk2020_x0.200m/`
(`pv jk2020 0.2`). The 0.1 m milestone was skipped (done earlier), as designed.
- Speed: linear fit 25–127 µs = 1466 m/s (−9.3 % vs D_CJ). Cell cycle in 2 µs windows: jumps at about 54, 74, 92,
  111 µs; the swing shrinks (1280–1680 m/s before 60 µs, about 1420–1600 m/s after 90 µs).
- Soot foil: still the two large start-up cells across the channel, now very regular (y wavelength 30 mm = half
  the height, x wavelength 58 mm). The ZND-started run had many smaller cells on the same mesh, so this pattern is
  set by the two hot circles, not (yet) by the mixture. A likely reason for the speed deficit; not yet checked.

**Milestone x = 0.1 m (job 3781064, 2026-12-01, 1 core, about 1 SU): done.** The front crossed 0.1 m at 59.0 µs.
The milestone uses save 60 µs, with the front at 0.1016 m and 157k cells. Plots are in `results/jk2020_x0.100m/`. The
ParaView data is in `local_data/jk2020_x0.100m/` (89 MB, not in git); open it with `pv jk2020 0.1`.

**Opening results in ParaView (`pv`, Mac).** `pv` is an alias in `~/.zshrc` (not in the repo) for
`05_runs/open_paraview.sh`. It opens any result folder in `local_data/` with `paraview_case.py`: soot foil first, then
any field (T, p, U, 9 species) from the colour drop-down, with preset colour maps; the camera fits the whole domain.
- `pv prop1 0.00026`: folder `prop1_0.00026`. `pv jk2020 0.1`: milestone `jk2020_x0.100m`, red line at 0.1 m.
- `pv prop1_cycle1`: a unique start of a folder name is enough; decomposed cases work too.
- `pv <folder> <time>`: a chosen save (default: the latest). `LINES="0.3 0.474" pv ...` for red lines.
- `pv <any path>`: a case folder anywhere (tab completion works), or a file: `case.foam`, `.vtu`, `.vtk`. ParaView
  reads an OpenFOAM folder through its `case.foam`, an empty marker file (created if missing); the data is in the
  time folders, `constant/polyMesh` and, for decomposed cases, `processor*/`.
- `pv strip`: the prop1 + cycle 1 strip, lab 0–0.8 m (`paraview_strip.py`). `pv` alone lists the folders.

**`local_data/` layout (Mac, not in git), since 2026-12-01:** one OpenFOAM case folder per save, `<run>_<time>/`
(`<time>/`, `constant/`, `system/`, `case.foam`), e.g. `prop1_0.0002`, `prop1_0.00026`; milestones as
`jk2020_x<x>m/`. VTK files only in `local_data/vtk/`. Combined domains (the 0–0.8 m strip) are made from the case
folders, never stored as data. `prop1_0.0002` (200 µs) was copied from `$SCRATCH` on 2026-12-01, md5-checked, and also
put in `$WORK/ozone_detonation/runs/prop1/0.0002`.

ParaView 6.2.1 on this Mac does not redraw its window after loading at startup (grey view, empty Pipeline Browser,
although the data is loaded) until the window is resized. `open_paraview.sh` waits until the data is loaded and resizes
the window by 1 pixel and back. This needs Accessibility permission for the app it is run from (System Settings →
Privacy & Security → Accessibility: Visual Studio Code / Terminal), switched on 2026-12-01.
- Speed: linear fit 25–60 µs = 1415 m/s (−12 % vs D_CJ). In 2 µs windows it swings between about 1280 and 1680
  m/s with a period of about 25 µs. It decays through each cell and jumps when triple points collide. This is a cell
  cycle, but with a mean still below D_CJ.
- Soot foil: the two hot circles (29 mm apart) set two large cells across the 60 mm channel (dominant y
  wavelength 30 mm). The cells are much larger than in the ZND-started run, so the structure is still the
  imposed one, not yet the mixture's own.
- The leading-shock position is flat at 2–5 µs and 28–30 µs (D ≈ 0–220 m/s in those windows). The curve continues
  afterwards with no jump, so this looks like an artefact of the shock detector (rightmost cell with p > 101425 Pa)
  rather than a real stop. Not checked further.

- **Run:** `jk2020_run.slurm` (skx-dev, 2 nodes, 96 ranks, 2 h) calls `smoke.slurm` with `RUN_NAME=jk2020`,
  `INIT=$SCRATCH/ozone_detonation/jk2020_init`, `CASE_SRC=03_case/jk2020_driver_of8`, saves every 1 µs, stops at
  `SW_LIMIT 0.475`. Resubmit the same command until the front reaches 0.475 m (about 5 jobs, about 20 SU after job 1; first estimate 4 jobs, 14-16 SU).
  `smoke.slurm` now takes `INIT` and `CASE_SRC` as variables; their defaults are the old fixed values, so the
  ZND runs are unchanged.
- **Plots every 0.1 m:** `milestones.slurm` (skx-dev, 1 core, ≤ 1 h, ≤ 1 SU), submitted after any run job. From
  the solver logs it finds when the leading shock passed 0.1, 0.2, 0.3, 0.4 m (and the final stop, "end"),
  takes the first 1 µs save after each crossing, reconstructs it, and runs `analyze_prop.py` with `T_MAX` = that
  save. Output per milestone in `$WORK/ozone_detonation/runs/jk2020/milestones/x<label>m/`:
  `fields_final.png` (maxp soot foil, p, T), `fields_species.png` (Ux + 9 mass fractions), `shock_speed.png`
  (up to that time), `maxp_zoom.png`, `maxp_spectra.png`, `prop_summary.json`, and `paraview/` (reconstructed
  save + `case.foam`, about 80 MB, opens directly in ParaView after download). Done milestones are skipped.
  maxp is a running maximum, so each soot foil shows the whole record from x = 0 to that milestone.
- **Choosing the distances (`-t`, from 2026-12-02):** `sbatch ~/ozone_detonation/05_runs/milestones.slurm -t 0.3,0.475`
  makes only `x0.300m/` and `x0.475m/` (metres, comma-separated; no automatic "end"). Without `-t`: 0.1 0.2 0.3 0.4
  plus "end", as before. Done milestones are still skipped. A distance reached after the last 1 µs save (0.475 m: the
  run stops between saves) uses the last save once the run has stopped; the log says so. Distances not reached are
  listed as "not reached". Tested on the Mac on a fake run folder (front, saves and stop like job 4) before use.
- **`analyze_prop.py` additions** (off unless used): `T_MAX` drops log entries after that time;
  `fields_species.png` is made only when `U` and the 9 species are in the time folder.
- **Tested on the laptop (2026-11-30):** `analyze_prop.py` with `T_MAX=3.5e-4` on cycle-1 data: shock history
  cut at 350 µs, all PNGs written, species figure laid out. The save-selection step of `milestones.slurm`, run on the
  cycle-1 logs: picks the first save after each crossing (e.g. 0.2 m crossed at 275.8 µs → save 300 µs in the
  sparse test set) and adds "end" at 441 µs.
