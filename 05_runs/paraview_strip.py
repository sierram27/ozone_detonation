# ParaView script: the whole run length (lab x = 0 - 0.80 m) in one view, with the red marker lines.
#   lab 0 - 0.30 m : prop1 at 260 us  /  0.30 - 0.80 m : prop1_cycle1 at 441.4 us, moved back +0.30 m
#   red lines: 0.30 m (switch from prop1 data to cycle-1 data), 0.474 m (front at the recycle)
# Opens on the soot foil (maxp). SWITCH FIELDS with the colour drop-down in the toolbar (where it says "maxp"):
# T, p, U, and the 9 species. Every field has its colour map and range set here in advance, and the red lines
# are separate objects, so they stay on whatever field is shown. For U, the drop-down next to it picks
# Magnitude / X / Y.
#   maxp is a history and continuous across 0.30 m; the other fields are snapshots of two different times.
# Open (Mac Terminal):
#   open -n -a /Applications/ParaView-6.2.1.app --args --script=$HOME/Documents/Research/repos/ozone_detonation/05_runs/paraview_strip.py
#   THEN RESIZE THE WINDOW ONCE (drag a corner): on this Mac the window does not redraw after loading at startup.
# PNG of the soot foil:  SAVE=foil.png /Applications/ParaView-6.2.1.app/Contents/bin/pvbatch <this file>
#   (FIELD=T etc. picks another field for the PNG)
import os
from paraview.simple import *

REPO = os.path.expanduser("~/Documents/Research/repos/ozone_detonation")
VTU = os.path.join(REPO, "05_runs/results/prop1_cycle1_441us/paraview/strip_lab_0_800mm.vtu")
SPECIES = ["H2", "O2", "H2O", "OH", "H", "O", "HO2", "H2O2", "AR"]
TITLES = {"maxp": "Peak pressure maxp (Pa)", "T": "Temperature T (K)", "p": "Pressure p (Pa)", "U": "Velocity U (m/s)",
          **{s: f"{s} mass fraction (-)" for s in SPECIES}}

strip = XMLUnstructuredGridReader(registrationName="prop1 + cycle1, lab 0-0.80 m", FileName=[VTU])
strip.UpdatePipeline()
info = strip.GetCellDataInformation()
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

t = Show(Text(registrationName="label", Text="lab x:  prop1 at 260 us to 0.30 m  /  cycle 1 at 441.4 us (moved back +0.30 m) from 0.30 m;"
                                              "  recycle at 0.474 m, front at 0.775 m.  Red lines: 0.30 m and 0.474 m"), view)
t.FontSize = 14; t.WindowLocation = "Upper Left Corner"
for x, name in ((0.30, "0.30 m: prop1 | cycle 1 data"), (0.474, "0.474 m: recycle (front at the cut)")):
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
