# ParaView script: final save of run prop1 (t = 260 us, front at 0.475 m), reconstructed, all fields.
# Opens on the soot foil (maxp, inverted grey, log scale, same range as the other foils); pick any other
# field (T, p, U, the 9 species) in ParaView's colour drop-down.
# Data: local_data/prop1_0.00026 (downloaded earlier; not in git).
#   paraview -s ~/Documents/Research/repos/ozone_detonation/05_runs/paraview_prop1_final.py
import os
from paraview.simple import *

CASE = os.path.expanduser("~/Documents/Research/repos/ozone_detonation/local_data/prop1_0.00026/case.foam")
r = OpenFOAMReader(registrationName="prop1 260us", FileName=CASE)
r.MeshRegions = ["internalMesh"]
r.UpdatePipelineInformation()
r.UpdatePipeline(max(r.TimestepValues))
scene = GetAnimationScene(); scene.UpdateAnimationUsingDataTimeSteps(); scene.AnimationTime = max(r.TimestepValues)

view = GetActiveViewOrCreate("RenderView")
d = Show(r, view); d.SetRepresentationType("Surface")
ColorBy(d, ("CELLS", "maxp"))
lut = GetColorTransferFunction("maxp")
lut.ApplyPreset("Grayscale", True); lut.InvertTransferFunction()
lut.AutomaticRescaleRangeMode = "Never"
lut.RescaleTransferFunction(1.5e5, 2.46e5); lut.UseLogScale = 1      # ColorBy resets the range, so set it after
GetOpacityTransferFunction("maxp").RescaleTransferFunction(1.5e5, 2.46e5)
bar = GetScalarBar(lut, view); bar.Title = "Peak pressure maxp (Pa)"; bar.ComponentTitle = ""
bar.Orientation = "Horizontal"; bar.WindowLocation = "Lower Center"; bar.Visibility = 1
t = Show(Text(registrationName="label", Text="prop1, final save t = 260 us (front at 0.475 m)"), view)
t.FontSize = 14; t.WindowLocation = "Upper Left Corner"
view.OrientationAxesVisibility = 0
view.CameraParallelProjection = 1
view.AxesGrid.Visibility = 1; view.AxesGrid.XTitle = "x (m)"; view.AxesGrid.YTitle = "y (m)"
view.CameraPosition = [0.25, 0.03, 1.0]; view.CameraFocalPoint = [0.25, 0.03, 0.0]; view.CameraViewUp = [0, 1, 0]
view.ResetCamera()                     # fit the whole 0.5 m channel to the window, whatever its shape
SetActiveSource(r)
Render(view)
