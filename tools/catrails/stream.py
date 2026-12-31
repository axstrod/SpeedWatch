"""Ordered parallel ranged download of one URL to stdout."""
import sys,urllib.request,time
from concurrent.futures import ThreadPoolExecutor
from collections import deque
url,size=sys.argv[1],int(sys.argv[2]);C=32<<20
def get(o):
    e=min(o+C,size)-1
    for a in range(12):
        try:
            b=urllib.request.urlopen(urllib.request.Request(url,headers={'Range':f'bytes={o}-{e}'}),timeout=60).read()
            if len(b)==e-o+1:return b
        except Exception as x: print(o,x,file=sys.stderr)
        time.sleep(1+a)
    raise SystemExit('failed %d'%o)
t=time.time()
with ThreadPoolExecutor(24) as ex:
    q=deque();o=0;done=0
    while o<size or q:
        while o<size and len(q)<48: q.append(ex.submit(get,o));o+=C
        b=q.popleft().result();sys.stdout.buffer.write(b);done+=len(b)
        if (done//C)%64==0: print(f'{done/1e9:.1f} GB {done/1e6/(time.time()-t):.0f} MB/s',file=sys.stderr,flush=True)
