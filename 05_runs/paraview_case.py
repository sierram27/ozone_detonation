# ParaView script: any OpenFOAM result folder (reconstructed or decomposed) or data file (.vtu, .vtk, case.foam),
# all fields.
# Opens on the soot foil (maxp, inverted grey, log scale); SWITCH FIELDS with the colour drop-down in the toolbar:
# T, p, U and the 9 species, each with its colour map, range and legend set here.
# Normally started by 05_runs/open_paraview.sh (alias pv), which sets:
#   CASE   folder with the case (case.foam is created if missing), or a data file
#   TIME   time to show (default: the latest; the nearest saved time is used)
#   LINES  x positions (m) of red marker lines, e.g. "0.30 0.474"; for jk2020_x<x>m folders the milestone x
# PNG:  CASE=<folder> SAVE=foil.png FIELD=T pvbatch <this file>
import os, re
from paraview.simple import *

CASE = os.path.abspath(os.path.expanduser(os.environ["CASE"]))
DATAFILE = None                                     # a .vtu/.vtk/... file instead of an OpenFOAM case folder
if os.path.isfile(CASE):
    if CASE.endswith(".foam"):
        CASE = os.path.dirname(CASE)
    else:
        DATAFILE = CASE
FOAM = os.path.join(CASE, "case.foam")
if DATAFILE is None and not os.path.exists(FOAM):
    open(FOAM, "w").close()
decomposed = DATAFILE is None and os.path.isdir(os.path.join(CASE, "processor0")) and not any(
    re.fullmatch(r"[0-9.e+-]+", d) and d != "0" for d in os.listdir(CASE))
LINES = os.environ.get("LINES", "")
m = re.search(r"_x([0-9.]+)m$", CASE)
if not LINES and m:
    LINES = m.group(1)
lines = [float(v) for v in LINES.split()]

SPECIES = ["H2", "O2", "H2O", "OH", "H", "O", "HO2", "H2O2", "AR"]
TITLES = {"maxp": "Peak pressure maxp (Pa)", "T": "Temperature T (K)", "p": "Pressure p (Pa)", "U": "Velocity U (m/s)",
          **{s: f"{s} mass fraction (-)" for s in SPECIES}}
RANGES = {"maxp": (1.5e5, 2.46e5), "T": (298.0, 3000.0)}   # same as the other soot foils

name = os.path.basename(CASE)
if DATAFILE:
    r = OpenDataFile(DATAFILE)
    RenameSource(name, r)
else:
    # For a decomposed case ParaView prints "case.foam contains no meshes" while the reader is created (it first
    # looks for a mesh outside processor*/). Harmless; open_paraview.sh closes the Output Messages window it opens.
    r = OpenFOAMReader(registrationName=name, FileName=FOAM)
    r.CaseType = "Decomposed Case" if decomposed else "Reconstructed Case"
    r.MeshRegions = ["internalMesh"]
r.UpdatePipelineInformation()
tv = r.TimestepValues if hasattr(r, "TimestepValues") else []                                      # a list, or a single number when there is one save
times = [float(v) for v in tv] if hasattr(tv, "__len__") else [float(tv)]
times = times or [0.0]
want = float(os.environ["TIME"]) if os.environ.get("TIME") else max(times)
t = min(times, key=lambda v: abs(v - want))
scene = GetAnimationScene(); scene.UpdateAnimationUsingDataTimeSteps(); scene.AnimationTime = t
r.UpdatePipeline(t)
info = r.GetCellDataInformation()
x0, x1, y0, y1, _, _ = r.GetDataInformation().GetBounds()

view = GetActiveViewOrCreate("RenderView")
d = Show(r, view)
d.SetRepresentationType("Surface")


def preset(lut, names):
    for n in names:                                       # preset names differ between ParaView versions
        try:
            lut.ApplyPreset(n, True); return
        except RuntimeError:
            pass


for f in TITLES:
    if info.GetArray(f) is None:
        continue
    lut = GetColorTransferFunction(f)
    if f == "maxp":
        preset(lut, ["Grayscale"]); lut.InvertTransferFunction()
    elif f == "T":
        preset(lut, ["Inferno", "Inferno (matplotlib)"])
    elif f == "U":
        preset(lut, ["Cool to Warm"])
    else:
        preset(lut, ["Viridis", "Viridis (matplotlib)"])
    lo, hi = RANGES.get(f) or info.GetArray(f).GetRange(-1 if f == "U" else 0)
    if hi <= lo:
        hi = lo + 1e-12
    lut.AutomaticRescaleRangeMode = "Never"
    lut.RescaleTransferFunction(lo, hi)
    if f == "maxp":
        lut.UseLogScale = 1
    GetOpacityTransferFunction(f).RescaleTransferFunction(lo, hi)
    bar = GetScalarBar(lut, view)
    bar.Title = TITLES[f]; bar.ComponentTitle = ""
    bar.Orientation = "Horizontal"; bar.WindowLocation = "Lower Center"; bar.Visibility = 0

FIELD = os.environ.get("FIELD", "maxp")
if info.GetArray(FIELD) is None:
    FIELD = next((f for f in TITLES if info.GetArray(f) is not None), None)
if FIELD:
    ColorBy(d, ("CELLS", FIELD))
    lut = GetColorTransferFunction(FIELD); d.LookupTable = lut
    if FIELD in RANGES:
        lut.RescaleTransferFunction(*RANGES[FIELD])       # ColorBy can reset the range
    GetScalarBar(lut, view).Visibility = 1

txt = name if DATAFILE else f"{name}, t = {t*1e6:.1f} us" + ("  (decomposed)" if decomposed else "")
if lines:
    txt += ";  red lines: " + ", ".join(f"x = {v:g} m" for v in lines)
lab = Show(Text(registrationName="label", Text=txt), view)
lab.FontSize = 14; lab.WindowLocation = "Upper Left Corner"
for v in lines:
    dl = Show(Line(registrationName=f"x = {v:g} m", Point1=[v, y0 - 0.004, 0.02], Point2=[v, y1 + 0.004, 0.02]), view)
    dl.AmbientColor = dl.DiffuseColor = [0.9, 0.1, 0.1]; dl.LineWidth = 2
view.OrientationAxesVisibility = 0
view.CameraParallelProjection = 1
view.AxesGrid.Visibility = 1; view.AxesGrid.XTitle = "x (m)"; view.AxesGrid.YTitle = "y (m)"
SetActiveSource(r)                                         # so the toolbar drop-down acts on the data
SetActiveView(view)
Render(view)                                               # first draw (the GUI resets the camera on it), then zoom

if os.environ.get("SAVE"):
    view.ViewSize = [2400, 700]
w, h = view.ViewSize                                       # fit the whole domain to the window, whatever its shape
xc, yc = (x0 + x1) / 2, (y0 + y1) / 2
view.CameraPosition = [xc, yc, 1.0]; view.CameraFocalPoint = [xc, yc, 0.0]; view.CameraViewUp = [0, 1, 0]
view.CameraParallelScale = max(0.75 * (y1 - y0), 0.54 * (x1 - x0) * h / max(w, 1))
if os.environ.get("SAVE"):
    SaveScreenshot(os.environ["SAVE"], view, ImageResolution=[2400, 700])
else:
    Render(view)
