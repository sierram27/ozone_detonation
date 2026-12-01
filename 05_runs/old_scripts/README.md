# 05_runs/old_scripts: retired scripts

Kept for reference; not used any more (2026-12-01: everything is viewed from OpenFOAM saves with `pv`).

| Script | What it did | Replaced by |
|---|---|---|
| `to_vtk.slurm` | one saved time as VTK (`foamToVTK`) | OpenFOAM saves in `local_data/` (docs/GUIDE.md part 12) |
| `paraview_maxp.py` | ParaView view of a VTK file (maxp) | `pv <folder>` (`../paraview_case.py`) |
| `export_strip_paraview.py` | wrote the 0–0.8 m strip as `.vtu` | `pv strip` (`../paraview_strip.py`, joined on the fly, identical result) |
| `paraview_prop1_final.py` | prop1 at 260 µs | `pv prop1 0.00026` |

Paths inside these scripts were not updated after the move.
