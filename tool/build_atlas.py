"""Build the bundled overview from Natural Earth 1:10m and GeoNames RO. See assets/maps/README.md."""
import math
from pathlib import Path
import struct
import sys
import zipfile
from osgeo import ogr

ogr.UseExceptions()
root = Path(sys.argv[1]).resolve()
out = bytearray(b'MAP1')
places = []
region = (19, 42, 31, 49.5)


def project(x, y):
    phi = math.radians(max(-85.05112878, min(85.05112878, y)))
    return (x + 180) / 360, (1 - math.asinh(math.tan(phi)) / math.pi) / 2


def features(name, local=False):
    source = ogr.Open('/vsizip/' + str(root / ('ne_10m_' + name + '.zip')))
    layer = source.GetLayer(0)
    if local:
        layer.SetSpatialFilterRect(*region)
    yield from layer


def shapes(geom, kind, tolerance):
    if geom.IsEmpty():
        return
    if geom.GetGeometryName() == 'POLYGON':
        if geom.GetArea() < tolerance ** 2:
            return
        geom = geom.GetGeometryRef(0)
    if geom.GetGeometryCount():
        for i in range(geom.GetGeometryCount()):
            shapes(geom.GetGeometryRef(i), kind, tolerance)
        return
    # Work with independent line strings, including polygon exterior rings.
    line = ogr.Geometry(ogr.wkbLineString)
    for x, y, *_ in geom.GetPoints():
        line.AddPoint_2D(x, y)
    points = line.Simplify(tolerance).GetPoints()
    if len(points) < (4 if kind in (0, 1) else 2):
        return
    out.extend(struct.pack('<BI', kind, len(points)))
    for x, y, *_ in points:
        out.extend(struct.pack('<ff', *project(x, y)))


for name, kind in [('land', 0), ('lakes', 1), ('rivers_lake_centerlines', 2),
                   ('admin_1_states_provinces_lines', 3), ('roads', 4),
                   ('admin_0_boundary_lines_land', 5)]:
    for feature in features(name, kind in (3, 4)):
        geom = feature.GetGeometryRef()
        west, east, south, north = geom.GetEnvelope()
        local = east >= 19 and west <= 31 and north >= 42 and south <= 49.5
        shapes(geom, kind, .002 if local and kind != 0 else .025)
out.append(255)


def add(name, x, y, zoom, population):
    places.append((zoom, -population, name, x, y))


for city in features('populated_places_simple'):
    if city['adm0_a3'] == 'ROU':
        continue
    g = city.GetGeometryRef()
    add(city['name'], g.GetX(), g.GetY(), max(3, min(9, city['scalerank'])), city['pop_max'] or 0)
with zipfile.ZipFile(root / 'RO.zip') as archive:
    for row in archive.read('RO.txt').decode().splitlines():
        c = row.split('\t')
        if c[6] != 'P' or c[7] not in ('PPL', 'PPLA', 'PPLA2', 'PPLA3', 'PPLA4', 'PPLC', 'PPLX'):
            continue
        pop = int(c[14])
        zoom = 3 if c[7] == 'PPLC' else 6 if pop >= 90000 else 7 if pop >= 25000 else 9 if pop >= 5000 else 10 if pop >= 1500 else 11
        name = c[1].translate(str.maketrans('ŞşŢţ', 'ȘșȚț'))
        if c[7] == 'PPLC':
            name = 'București'
        add(name, float(c[5]), float(c[4]), zoom, pop)
for zoom, _, name, x, y in sorted(places):
    label = name.encode()
    out.extend(struct.pack('<ffBB', *project(x, y), zoom, len(label)))
    out.extend(label)
Path('assets/maps/earth.bin').write_bytes(out)
print(len(out), 'bytes,', len(places), 'places')
