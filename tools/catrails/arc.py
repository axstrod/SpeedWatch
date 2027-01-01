"""Download an ArcGIS layer for California as GeoJSON lines. arc.py out url where outFields"""
import sys,json,urllib.request,urllib.parse,time
from concurrent.futures import ThreadPoolExecutor
out,url,where,fields=sys.argv[1:5]
def q(**k):
    k.setdefault('f','json')
    for a in range(8):
        try:
            d=json.load(urllib.request.urlopen(urllib.request.Request(url+'/query',data=urllib.parse.urlencode(k).encode(),headers={'User-Agent':'trail-data/1.0'}),timeout=90))
            if 'error' in d: raise Exception(d['error'])
            return d
        except Exception as x: err=x;time.sleep(1+a)
    raise SystemExit(f'{url}: {err}')
base=dict(where=where)
if len(sys.argv)>5: base.update(geometry=sys.argv[5],geometryType='esriGeometryEnvelope',inSR=4326,spatialRel='esriSpatialRelIntersects')
r=q(**base,returnIdsOnly='true');ids=sorted(r.get('objectIds') or []);oid=r.get('objectIdFieldName')
ch=[ids[i:i+200] for i in range(0,len(ids),200)]
def g(c): return q(objectIds=','.join(map(str,c)),outFields=fields,outSR=4326,geometryPrecision=6,returnGeometry='true')['features']
with ThreadPoolExecutor(5) as ex: fs=[f for p in ex.map(g,ch) for f in p]
json.dump(fs,open(out,'w'));print(out,len(ids),len(fs))
