"""Where the US road finder gets its data. Everything here is public and needs no key.

- Roads, places, counties, parks: Overture Maps (OpenStreetMap data, ODbL), on AWS.
- Ground cover: ESA WorldCover 2021 (CC BY 4.0), on AWS.
- Elevation: USGS 3DEP 1 arc-second (public domain), on AWS.
"""
import math
import os
import time

import numpy as np
import pyarrow.compute as pc
import pyarrow.dataset as ds
import pyarrow.fs as fs
import rasterio
from rasterio.enums import Resampling
from rasterio.windows import from_bounds

RELEASE = "2026-12-16.0"
ROOT = f"overturemaps-us-west-2/release/{RELEASE}/"
WORLDCOVER = "https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/ESA_WorldCover_10m_2021_v200_{}_Map.tif"
USGS = "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/{r}/TIFF/current/{t}/USGS_{r}_{t}.tif"
GDAL = dict(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", AWS_NO_SIGN_REQUEST="YES",
            GDAL_HTTP_MERGE_CONSECUTIVE_RANGES="YES", GDAL_HTTP_MAX_RETRY="5", GDAL_HTTP_RETRY_DELAY="2",
            CPL_VSIL_CURL_ALLOWED_EXTENSIONS=".tif")

_s3 = None


def s3():
    global _s3
    if _s3 is None:
        kw = {}
        ca = os.path.expanduser("~/.ccr/ca-bundle.crt")
        if os.path.exists(ca):
            kw["tls_ca_file_path"] = ca
        if os.environ.get("HTTPS_PROXY"):
            kw["proxy_options"] = os.environ["HTTPS_PROXY"]
        _s3 = fs.S3FileSystem(anonymous=True, region="us-west-2", **kw)
    return _s3


def overture(kind, box, columns, where=None):
    """Rows of an Overture type whose bounding box touches box (w, s, e, n)."""
    f = ds.field
    e = ((f("bbox", "xmin") <= box[2]) & (f("bbox", "xmax") >= box[0])
         & (f("bbox", "ymin") <= box[3]) & (f("bbox", "ymax") >= box[1]))
    if where is not None:
        e = e & where
    for attempt in range(4):
        try:
            return ds.dataset(ROOT + kind, filesystem=s3(), format="parquet").to_table(columns=columns, filter=e)
        except OSError:
            if attempt == 3:
                raise
            time.sleep(5 * (attempt + 1))


class Grid:
    """A raster over box at `n` cells per degree, row 0 at the north."""

    def __init__(self, box, n):
        self.box, self.n = box, n
        self.w = int(round((box[2] - box[0]) * n))
        self.h = int(round((box[3] - box[1]) * n))

    def rc(self, lon, lat):
        c = np.clip(((np.asarray(lon) - self.box[0]) * self.n).astype(int), 0, self.w - 1)
        r = np.clip(((self.box[3] - np.asarray(lat)) * self.n).astype(int), 0, self.h - 1)
        return r, c


def _mosaic(grid, tiles, fill, dtype, resampling):
    out = np.full((grid.h, grid.w), fill, dtype)
    missing = 0
    with rasterio.Env(**GDAL):
        for urls, tb in tiles:
            w, s = max(tb[0], grid.box[0]), max(tb[1], grid.box[1])
            e, n = min(tb[2], grid.box[2]), min(tb[3], grid.box[3])
            if w >= e or s >= n:
                continue
            c0, c1 = round((w - grid.box[0]) * grid.n), round((e - grid.box[0]) * grid.n)
            r0, r1 = round((grid.box[3] - n) * grid.n), round((grid.box[3] - s) * grid.n)
            if c1 <= c0 or r1 <= r0:
                continue
            src = None
            for u in urls:
                src = _open(u)
                if src:
                    break
            if not src:
                missing += 1
                continue
            with src:
                a = src.read(1, window=from_bounds(w, s, e, n, src.transform), out_shape=(r1 - r0, c1 - c0),
                             resampling=resampling, boundless=False).astype(dtype)
                if src.nodata is not None:
                    a[a == dtype(src.nodata)] = fill
            out[r0:r1, c0:c1] = a
    return out, missing


def _open(url):
    for attempt in range(4):
        try:
            return rasterio.open(url)
        except rasterio.errors.RasterioIOError as err:
            if "404" in str(err) or "not exist" in str(err):   # no tile there (open sea, outside the US)
                return None
            if attempt == 3:
                raise
            time.sleep(3 * (attempt + 1))


def _ll(v, pos, neg, width):
    return f"{pos if v >= 0 else neg}{abs(v):0{width}d}"


def landcover(grid):
    b = grid.box
    tiles = []
    for lat in range(3 * math.floor(b[1] / 3), math.ceil(b[3]), 3):
        for lon in range(3 * math.floor(b[0] / 3), math.ceil(b[2]), 3):
            name = _ll(lat, "N", "S", 2) + _ll(lon, "E", "W", 3)
            tiles.append(([WORLDCOVER.format(name)], (lon, lat, lon + 3, lat + 3)))
    # No tile means open sea, which WorldCover leaves out.
    return _mosaic(grid, tiles, 80, np.uint8, Resampling.nearest)[0]


def elevation(grid):
    """Metres above sea level. Missing tiles come back as NaN."""
    b = grid.box
    tiles = []
    for lat in range(math.floor(b[1]), math.ceil(b[3])):
        for lon in range(math.floor(b[0]), math.ceil(b[2])):
            t = _ll(lat + 1, "n", "s", 2) + _ll(lon, "e", "w", 3)
            tiles.append(([USGS.format(r="1", t=t), USGS.format(r="2", t=t)], (lon, lat, lon + 1, lat + 1)))
    a, missing = _mosaic(grid, tiles, np.nan, np.float32, Resampling.bilinear)
    a[(a < -500) | (a > 7000)] = np.nan
    return a, missing
