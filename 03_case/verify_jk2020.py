"""Check the setFields result of 03_case/jk2020_driver_of8 (run inside the case, after setFields).
Cell centres are exact for the uniform blockMesh grid (1000 x 120 cells of 0.5 mm, cell id = ix + 1000*iy),
so every cell's expected region is known. Each field must match its region's value in EVERY cell.
    python verify_jk2020.py            -> exit code 0 if all checks pass"""
import re, sys
import numpy as np

NX, NY, H = 1000, 120, 0.0005
FRESH  = dict(p=6670,  T=298,  H2=0.012772427774961983, O2=0.10136213887480991, H2O=0.0, OH=0.0, AR=0.8858654333502279)
PRIMER = dict(p=6670,  T=350,  H2=0.012765550439802023, O2=0.10130756026110743, H2O=0.0, OH=0.0005384516774050422, AR=0.8853884376216855)
DRIVER = dict(p=5.5e5, T=3500, H2=0.0, O2=0.0, H2O=0.1012647355578092, OH=0.00047799316059718596, AR=0.8982572712815937)
CIRCLES = [(0.019, 0.015), (0.019, 0.044)]
R = 0.0025

ix, iy = np.meshgrid(np.arange(NX), np.arange(NY))        # row-major: id = ix + NX*iy
x, y = ((ix + 0.5) * H).ravel(), ((iy + 0.5) * H).ravel()
region = np.zeros(x.size, int)                             # 0 fresh, 1 primer, 2 driver (box), 3/4 circle 1/2
region[(x > 0.015) & (x < 0.025)] = 1
region[x < 0.015] = 2
for k, (cx, cy) in enumerate(CIRCLES):
    region[(x - cx) ** 2 + (y - cy) ** 2 < R ** 2] = 3 + k
VALUES = [FRESH, PRIMER, DRIVER, DRIVER, DRIVER]


def read(name):
    s = open(f"0/{name}").read()
    m = re.search(r"internalField\s+uniform\s+([-\d.eE+]+)\s*;", s)
    if m:
        return np.full(x.size, float(m.group(1)))
    m = re.search(r"internalField\s+nonuniform\s+List<scalar>\s*(\d+)\s*\((.*?)\)\s*;", s, re.S)
    return np.array(m.group(2).split(), float)


ok = True
def check(cond, msg):
    global ok
    print(("PASS " if cond else "FAIL ") + msg)
    ok &= bool(cond)

print("cells per region:", {n: int((region == i).sum()) for i, n in enumerate(["fresh", "primer", "driver box", "circle 1", "circle 2"])})
check(CIRCLES[0][0] == CIRCLES[1][0], f"both circles at the same x = {CIRCLES[0][0]} m (setFieldsDict)")
sd = open("system/setFieldsDict").read()
centres = re.findall(r"p1 \(([\d.]+) ([\d.]+) -1\)", sd)
check([(float(a), float(b)) for a, b in centres] == CIRCLES, f"setFieldsDict circle centres {centres} match the checker")
check(int((region == 3).sum()) == int((region == 4).sum()) > 0, "the two circles have the same (non-zero) cell count")
check(((region >= 3)).sum() == ((region >= 3) & (x > 0.015)).sum(), "both circles lie fully outside the driver box")

fields = {f: read(f) for f in FRESH}
for f, v in fields.items():
    check(v.size == x.size, f"{f}: {v.size} values (expected {x.size})")
    if v.size != x.size:
        continue
    exp = np.array([VALUES[r][f] for r in range(5)])[region]
    bad = ~np.isclose(v, exp, rtol=1e-9, atol=1e-12)
    check(not bad.any(), f"{f}: every cell equals its region value  (min {v.min():.6g}, max {v.max():.6g}, mismatches {int(bad.sum())})")
Ysum = sum(fields[s] for s in ["H2", "O2", "H2O", "OH", "AR"])
check(np.allclose(Ysum, 1.0, atol=1e-12), f"sum of mass fractions = 1 in every cell (max |sum-1| = {abs(Ysum - 1).max():.2e})")
U = open("0/U").read()
check(re.search(r"internalField\s+uniform\s+\(0 0 0\)", U) is not None, "U = (0 0 0) everywhere (gas at rest)")
for f in ["H", "O", "HO2", "H2O2"]:
    try:
        open(f"0/{f}")
        check(False, f"0/{f} should not exist (Ydefault = 0 applies)")
    except FileNotFoundError:
        pass
print("ALL CHECKS PASSED" if ok else "SOME CHECKS FAILED")
sys.exit(0 if ok else 1)
