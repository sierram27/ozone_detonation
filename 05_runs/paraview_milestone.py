# ParaView script: one jk2020 milestone save (made by milestones.slurm, downloaded to local_data/jk2020_x<label>m/).
# Opens on the soot foil (maxp). SWITCH FIELDS with the colour drop-down in the toolbar (where it says "maxp"):
# T, p, U, and the 9 species; each has its colour map, range and legend set here. Red line = the milestone x.
# Download a milestone first (Mac Terminal, from the repo):
#   rsync -a stampede3:'$WORK'/ozone_detonation/runs/jk2020/milestones/x0.100m/paraview/ local_data/jk2020_x0.100m/
# Open:  paraview -s ~/Documents/Research/repos/ozone_detonation/05_runs/paraview_milestone.py
#   another milestone:  MILESTONE=0.200 paraview -s ...      PNG:  SAVE=foil.png FIELD=T pvbatch <this file>
import os
from paraview.simple import *

REPO = os.path.expanduser("~/Documents/Research/repos/ozone_detonation")
MS = os.environ.get("MILESTONE", "0.100")
CASE = os.path.join(REPO, f"local_data/jk2020_x{MS}m/case.foam")
SPECIES = ["H2", "O2", "H2O", "OH", "H", "O", "HO2", "H2O2", "AR"]
TITLES = {"maxp": "Peak pressure maxp (Pa)", "T": "Temperature T (K)", "p": "Pressure p (Pa)", "U": "Velocity U (m/s)",
          **{s: f"{s} mass fraction (-)" for s in SPECIES}}

r = OpenFOAMReader(registrationName=f"jk2020 x = {MS} m", FileName=CASE)
r.MeshRegions = ["internalMesh"]
r.UpdatePipelineInformation()
tlast = max(r.TimestepValues)
scene = GetAnimationScene(); scene.UpdateAnimationUsingDataTimeSteps(); scene.AnimationTime = tlast
r.UpdatePipeline(tlast)
info = r.GetCellDataInformation()
view = GetActiveViewOrCreate("RenderView")
d = Show(r, view)
d.SetRepresentationType("Surface")


def preset(lut, names):
    for name in names:                                   # preset names differ between ParaView versions
        try:
            lut.ApplyPreset(name, True); return
        except RuntimeError:
            pass


RANGES = {"maxp": (1.5e5, 2.46e5), "T": (298.0, 3000.0)}   # same as the other soot foils / strip view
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
    lut.AutomaticRescaleRangeMode = "Never"
    lut.RescaleTransferFunction(lo, hi)
    if f == "maxp":
        lut.UseLogScale = 1
    GetOpacityTransferFunction(f).RescaleTransferFunction(lo, hi)
    bar = GetScalarBar(lut, view)
    bar.Title = TITLES[f]; bar.ComponentTitle = ""
    bar.Orientation = "Horizontal"; bar.WindowLocation = "Lower Center"; bar.Visibility = 0

FIELD = os.environ.get("FIELD", "maxp")
ColorBy(d, ("CELLS", FIELD))
lut = GetColorTransferFunction(FIELD); d.LookupTable = lut
if FIELD in RANGES:
    lut.RescaleTransferFunction(*RANGES[FIELD])           # ColorBy can reset the range
GetScalarBar(lut, view).Visibility = 1

x = float(MS)
t = Show(Text(registrationName="label", Text=f"jk2020 (Johnson & Kercher 2020 start), save t = {tlast*1e6:.0f} us;"
                                              f"  red line: milestone x = {x:.2f} m"), view)
t.FontSize = 14; t.WindowLocation = "Upper Left Corner"
dl = Show(Line(registrationName=f"x = {x:.2f} m", Point1=[x, -0.004, 0.5], Point2=[x, 0.064, 0.5]), view)
dl.AmbientColor = dl.DiffuseColor = [0.9, 0.1, 0.1]; dl.LineWidth = 2
view.OrientationAxesVisibility = 0
view.CameraParallelProjection = 1
view.AxesGrid.Visibility = 1; view.AxesGrid.XTitle = "x (m)"; view.AxesGrid.YTitle = "y (m)"
view.CameraPosition = [0.25, 0.03, 1.0]; view.CameraFocalPoint = [0.25, 0.03, 0.0]; view.CameraViewUp = [0, 1, 0]
view.CameraParallelScale = 0.08
SetActiveSource(r)                                         # so the toolbar drop-down acts on the data
if os.environ.get("SAVE"):
    view.ViewSize = [2400, 700]
    SaveScreenshot(os.environ["SAVE"], view, ImageResolution=[2400, 700])
else:
    Render(view)
