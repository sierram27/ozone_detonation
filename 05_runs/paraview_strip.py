# ParaView script: a whole run length (lab x = 0 - 0.80 m) in one view, with red marker lines.
# Two saves joined on the fly from local_data/ (no VTK file), with exactly the steps of the retired
# old_scripts/export_strip_paraview.py: the run before the recycle cut at x = 0.30 m keeping whole cells, cycle 1
# moved back +0.30 m, the two appended into one dataset.
#   pv strip            prop1:  prop1_0.00026 (260 us) to 0.30 m  /  prop1_cycle1_0.000441 (441.4 us) from 0.30 m
#   pv strip jk2020     jk2020: jk2020_x0.475m (301 us, the recycle's source) to 0.30 m  /  the NEWEST
#                       local_data/jk2020_cycle1_<time> save from 0.30 m (so a later download is picked up)
#   red lines: 0.30 m (switch from the first run's data to cycle-1 data) and the front at the recycle
#   (0.474 m prop1, 0.473 m jk2020). The label gives both times and the front now (solver test p > 101425 Pa).
# Opens on the soot foil (maxp). SWITCH FIELDS with the colour drop-down in the toolbar (where it says "maxp"):
# T, p, U, and the 9 species. Every field has its colour map and range set here in advance, and the red lines
# are separate objects, so they stay on whatever field is shown. For U, the drop-down next to it picks
# Magnitude / X / Y.
#   maxp is a history and continuous across 0.30 m; the other fields are snapshots of two different times.
# Open (Mac Terminal), no manual step:   pv strip   /   pv strip jk2020   (= 05_runs/open_paraview.sh strip [run])
#   (plain  open -n -a ... --script=<this file>  leaves the window grey until it is resized)
# PNG of the soot foil:  STRIP=jk2020 SAVE=foil.png /Applications/ParaView-6.2.1.app/Contents/bin/pvbatch <this file>
#   (FIELD=T etc. picks another field for the PNG)
import glob, os, re
from paraview.simple import *

LD = os.path.expanduser("~/Documents/Research/repos/ozone_detonation/local_data")
SHIFT = 0.30
P_SHOCK = 101325 + 100                                    # the solver's leading-shock test
STRIPS = {   # run: (folder before the recycle, cycle-1 folder pattern, front at the recycle (m, lab))
    "prop1":  ("prop1_0.00026",  "prop1_cycle1_0.*",  0.474),
    "jk2020": ("jk2020_x0.475m", "jk2020_cycle1_0.*", 0.473),
}
RUN = os.environ.get("STRIP", "prop1") or "prop1"
if RUN not in STRIPS:
    raise SystemExit(f"STRIP={RUN}: known strips are {', '.join(STRIPS)}")
LEFT, PATTERN, X_RECYCLE = STRIPS[RUN]
cands = [d for d in glob.glob(os.path.join(LD, PATTERN)) if re.search(r"_0\.[0-9]+$", d)]
if not cands:
    raise SystemExit(f"no {PATTERN} folder in {LD}")
RIGHT = max(cands, key=lambda d: float(d.rsplit("_", 1)[1]))   # the newest cycle-1 save
SPECIES = ["H2", "O2", "H2O", "OH", "H", "O", "HO2", "H2O2", "AR"]
FIELDS = ["maxp", "T", "p", "U"] + SPECIES
TITLES = {"maxp": "Peak pressure maxp (Pa)", "T": "Temperature T (K)", "p": "Pressure p (Pa)", "U": "Velocity U (m/s)",
          **{s: f"{s} mass fraction (-)" for s in SPECIES}}


def reader(folder, name):
    case = os.path.join(LD, folder) if not os.path.isabs(folder) else folder
    foam = os.path.join(case, "case.foam")
    if not os.path.exists(foam):
        open(foam, "w").close()
    decomposed = os.path.isdir(os.path.join(case, "processor0")) and not any(
        re.fullmatch(r"[0-9.e+-]+", d) and d != "0" for d in os.listdir(case))
    r = OpenFOAMReader(registrationName=name, FileName=foam)
    r.CaseType = "Decomposed Case" if decomposed else "Reconstructed Case"
    r.MeshRegions = ["internalMesh"]; r.CellArrays = FIELDS
    r.UpdatePipelineInformation()
    tv = r.TimestepValues
    t = max(tv) if hasattr(tv, "__len__") else float(tv)  # a single number when there is one save
    r.UpdatePipeline(t)
    return r, t


p1, t1 = reader(LEFT, f"{RUN} {LEFT}")
left = Clip(registrationName=f"{RUN} x<0.30", Input=MergeBlocks(Input=p1))
left.ClipType = "Plane"; left.ClipType.Origin = [SHIFT, 0, 0]; left.ClipType.Normal = [1, 0, 0]
left.Invert = 1; left.Crinkleclip = 1                     # whole cells with x < 0.30 (a cell edge)

c1, t2 = reader(RIGHT, f"cycle1 {os.path.basename(RIGHT)}")
right = Transform(registrationName="cycle1 moved +0.30", Input=MergeBlocks(Input=c1))
right.Transform.Translate = [SHIFT, 0, 0]

strip = AppendDatasets(registrationName=f"{RUN} + cycle1, lab 0-0.80 m", Input=[left, right])
strip.UpdatePipeline()
info = strip.GetCellDataInformation()

shock = Threshold(Input=right, Scalars=["CELLS", "p"])    # front now = right edge of the cells above the shock test
try:
    shock.LowerThreshold = P_SHOCK; shock.UpperThreshold = 1e12; shock.ThresholdMethod = "Between"
except AttributeError:                                    # older ParaView
    shock.ThresholdRange = [P_SHOCK, 1e12]
shock.UpdatePipeline()
x_front = shock.GetDataInformation().GetBounds()[1]
Delete(shock)

view = GetActiveViewOrCreate("RenderView")
d = Show(strip, view)
d.SetRepresentationType("Surface")


def preset(lut, names):
    for name in names:                                   # preset names differ between ParaView versions
        try:
            lut.ApplyPreset(name, True); return
        except RuntimeError:
            pass


# colour map + fixed range for EVERY field, so switching in the drop-down shows it properly at once
for f in TITLES:
    if info.GetArray(f) is None:
        continue
    lut = GetColorTransferFunction(f)
    if f == "maxp":
        preset(lut, ["Grayscale"]); lut.InvertTransferFunction(); lo, hi = 1.5e5, 2.46e5   # dark = high peak pressure
    elif f == "T":
        preset(lut, ["Inferno", "Inferno (matplotlib)"]); lo, hi = 298.0, 3000.0
    elif f == "U":
        preset(lut, ["Cool to Warm"]); lo, hi = info.GetArray("U").GetRange(-1)                # magnitude range
    else:
        preset(lut, ["Viridis", "Viridis (matplotlib)"]); lo, hi = info.GetArray(f).GetRange()
    lut.AutomaticRescaleRangeMode = "Never"
    lut.RescaleTransferFunction(lo, hi)
    if f == "maxp":
        lut.UseLogScale = 1                                # after a positive range (a range from 0 warns)
    GetOpacityTransferFunction(f).RescaleTransferFunction(lo, hi)
    bar = GetScalarBar(lut, view)
    bar.Title = TITLES[f]; bar.ComponentTitle = ""
    bar.Orientation = "Horizontal"; bar.WindowLocation = "Lower Center"
    bar.Visibility = 0                                     # only the shown field's legend is switched on below

FIELD = os.environ.get("FIELD", "maxp")
ColorBy(d, ("CELLS", FIELD))
d.LookupTable = GetColorTransferFunction(FIELD)
lut = d.LookupTable
if FIELD == "maxp":                                        # ColorBy can reset the range; set it again
    lut.RescaleTransferFunction(1.5e5, 2.46e5)
elif FIELD == "T":
    lut.RescaleTransferFunction(298.0, 3000.0)
GetScalarBar(lut, view).Visibility = 1                     # when you switch fields, ParaView shows that field's legend

t = Show(Text(registrationName="label", Text=f"lab x:  {RUN} at {t1*1e6:.1f} us to 0.30 m  /  cycle 1 at {t2*1e6:.1f} us "
                                              f"(moved back +0.30 m) from 0.30 m;  recycle at {X_RECYCLE:g} m, front now at "
                                              f"{x_front:.3f} m.  Red lines: 0.30 m and {X_RECYCLE:g} m"), view)
t.FontSize = 14; t.WindowLocation = "Upper Left Corner"
for x, name in ((0.30, f"0.30 m: {RUN} | cycle 1 data"), (X_RECYCLE, f"{X_RECYCLE:g} m: recycle (front at the cut)")):
    ln = Line(registrationName=name, Point1=[x, -0.004, 0.02], Point2=[x, 0.064, 0.02])
    dl = Show(ln, view); dl.AmbientColor = dl.DiffuseColor = [0.9, 0.1, 0.1]; dl.LineWidth = 2
view.OrientationAxesVisibility = 0
view.CameraParallelProjection = 1
view.AxesGrid.Visibility = 1
view.AxesGrid.XTitle = "x (m), lab"; view.AxesGrid.YTitle = "y (m)"
SetActiveSource(strip)                                     # so the toolbar drop-down acts on the strip
Render(view)                                               # first draw (the GUI resets the camera on it), then set the zoom
if os.environ.get("SAVE"):
    view.ViewSize = [2400, 700]
w, h = view.ViewSize                                       # zoom so 0 - 0.8 m fits the window, whatever its shape
view.CameraPosition = [0.40, 0.03, 1.0]; view.CameraFocalPoint = [0.40, 0.03, 0.0]; view.CameraViewUp = [0, 1, 0]
view.CameraParallelScale = max(0.045, 0.43 * h / max(w, 1))
if os.environ.get("SAVE"):
    SaveScreenshot(os.environ["SAVE"], view, ImageResolution=[2400, 700])
else:
    Render(view)
