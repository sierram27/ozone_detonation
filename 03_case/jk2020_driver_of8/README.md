# `jk2020_driver_of8`: paper initialization (driver + two hot circles)

A second case that starts **from rest, with no detonation yet**. It uses the initial condition of
Johnson & Kercher, *J. Comput. Phys.* 423 (2020) 109826, Sec. 5.3–5.4, Eqs. (5.3)–(5.4), Fig. 5.9 (page 34).
A high-pressure, hot driver launches a shock. The reaction catches up and a detonation forms; the two hot
circles perturb it so that cells develop.

It is a copy of `../coarse_mesh_slip_of8` (the ZND baseline). The baseline and its runs are not touched.

## Initial condition (`system/setFieldsDict`, applied by OpenFOAM's `setFields`)
All gas at rest (`0/U` = 0).

| Region | Mole ratio | p (Pa) | T (K) | Mass fractions (Cantera, FFCM2) |
|---|---|---|---|---|
| fresh gas, x > 0.025 m | Ar:O2:H2 = 7:1:2 | 6670 | 298 | H2 0.012772, O2 0.101362, AR 0.885865 |
| primer, 0.015 < x < 0.025 m | Ar:O2:H2:OH = 7:1:2:0.01 | 6670 | 350 | H2 0.012766, O2 0.101308, OH 0.000538, AR 0.885388 |
| driver, x < 0.015 m | Ar:H2O:OH = 8:2:0.01 | 5.5e5 | 3500 | H2O 0.101265, OH 0.000478, AR 0.898257 |
| circles, r = 2.5 mm, at (0.019, 0.015) and (0.019, 0.044) m | as the driver | 5.5e5 | 3500 | as the driver |

- The regions are applied in the order of the table (later ones overwrite earlier ones).
- x = 0.015 and 0.025 m are cell faces of the 0.5 mm mesh, so the strips are exact. The circles are
  staircased (5 cells per radius); in the paper they were grid-aligned on a triangle mesh.
- The mass fractions come from the mole ratios with Cantera and `constant/FFCM2_H2_Ar.yaml`
  (laptop, `sdtoolbox` env). Check: the fresh-gas values are identical to the ones already in Ryan's
  Stanford `setFieldsDict`.

## Differences from the paper (all deliberate)
| Item | Paper | Here | Why |
|---|---|---|---|
| Mechanism | Westbrook | **FFCM2** | AGENTS.md rule 8 |
| Domain | 0.45 × 0.06 m | 0.5 × 0.06 m, 1000 × 120 cells, AMR 2 (0.125 mm finest) | user decision 2026-11-30: same mesh as the baseline, so only the initial condition differs |
| Left/right boundaries | walls | **zeroGradient** (as the Stanford case) | user decision 2026-11-30. The driver gas can flow out on the left, so the start-up is weaker than in the paper |
| Top/bottom | walls | slip walls | same thing for an inviscid run |
| Circle 2 | Eq. 5.4: (0.010, 0.044) | **(0.019, 0.044)** | at x = 0.010 the circle lies wholly inside the driver and does nothing; Figs. 5.9/5.11 show both circles at x ≈ 0.02. User decision 2026-11-30 (worth confirming with Ryan) |
| Method | DG p = 1, h = 90 µm | finite volume (detonationFoam, Kurganov), as the baseline | the solver is fixed |

Everything else (solver, schemes, AMR, time-step control, FFCM2 files) is the same as the baseline;
see `../CHANGES.md` #14.

## Files changed vs `coarse_mesh_slip_of8`
- `system/setFieldsDict`: the regions above (the header is Ryan's).
- `0/OH`: new field (copy of `0/H2O` with the name changed). `setFields` can only set a field that has a file.

## Status
- 2026-11-30: case files written on the laptop. Not yet meshed or run.
- Init job: `../jk2020_init.slurm` (skx-dev, 1 core, 15 min limit, < 0.3 SU):
  blockMesh → setFields → `../verify_jk2020.py` → 2 serial solver steps → copy of `0/` + logs to
  `$WORK/ozone_detonation/jk2020_init_<jobid>`. The run case is `$SCRATCH/ozone_detonation/jk2020_init`.
- `verify_jk2020.py` computes each cell's region from the exact uniform-grid cell centres and requires every
  field to equal its region value in every cell, ΣY = 1, U = 0, and both circles at the same x
  (expected cells: fresh 114 000, primer 2 240, driver box 3 600, each circle 80). Tested on the laptop with
  synthetic fields: passes, and a single wrong cell makes it fail.
- Copy the repo to Stampede3 first (Mac; `~/ozone_detonation` there is an rsync copy, not a git clone; GUIDE part 4):
  `rsync -av --exclude .git --exclude local_data ~/Documents/Research/repos/ozone_detonation/ stampede3:ozone_detonation/`
- Submit:
  `cd $SCRATCH/ozone_detonation/logs && sbatch ~/ozone_detonation/03_case/jk2020_init.slurm`
- **Init job 3776826 (2026-11-30, skx-dev, 1 core, 2 min 43 s): all checks passed.** `checkMesh`: 120 000 cells, Mesh OK.
  setFields applied the 2 boxes and both cylinders (p1 = (0.019 0.015) and (0.019 0.044), r = 0.0025). Per-cell check:
  fresh 114 000, primer 2 240, driver box 3 600, circles 80 + 80 cells; every field equals its region value in every
  cell (0 mismatches); max |ΣY − 1| = 6e-13; U = 0. Two serial solver steps: 9 species / 27 reactions read,
  `solverType = Euler`, no errors; p max 550 000 → 549 946 Pa and T max 3500 → 3499.6 K after 2.6 ns (the driver
  starts to expand, as expected). Initialized case: `$SCRATCH/ozone_detonation/jk2020_init`; copy of `0/` + logs:
  `$WORK/ozone_detonation/jk2020_init_3776826`.
- **Complete, ready-to-run copy (2026-12-01):** `$WORK/ozone_detonation/jk2020_init_case/` = `0/`, `constant/` (with
  `polyMesh`), `system/`, `case.foam`; 44 files, 17 MB, md5-checked against `$SCRATCH/.../jk2020_init` (the older
  `jk2020_init_3776826` has `0/` but no mesh). A new run from the circle start (e.g. after a `$SCRATCH` purge):
  `sbatch --export=ALL,RUN_NAME=<new>,INIT=$WORK/ozone_detonation/jk2020_init_case ~/ozone_detonation/05_runs/jk2020_run.slurm`.
  `jk2020_init.slurm` can also rebuild it (2 min, 1 core).
- Next: propagation run `05_runs/jk2020_run.slurm` with plots every 0.1 m from `05_runs/milestones.slurm`; see `05_runs/README.md`, "Run jk2020".
