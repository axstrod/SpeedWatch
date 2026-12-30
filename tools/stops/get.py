import pyarrow.fs as fs, pyarrow.dataset as ds, pyarrow.parquet as pq, pyarrow.compute as pc, os, sys,time
theme,typ,cols,out=sys.argv[1],sys.argv[2],sys.argv[3].split(','),sys.argv[4]
W,E,S,N=map(float,sys.argv[5].split(','))
s3=fs.S3FileSystem(anonymous=True,region='us-west-2',proxy_options=os.environ.get('HTTPS_PROXY'),tls_ca_file_path=os.path.expanduser('~/.ccr/ca-bundle.crt')) if True else None
t=time.time()
d=ds.dataset(f'overturemaps-us-west-2/release/2026-12-16.0/theme={theme}/type={typ}/',filesystem=s3,format='parquet')
print([ (f.name,str(f.type)[:90]) for f in d.schema])
b=lambda n:pc.field('bbox',n)
f=(b('xmin')<E)&(b('xmax')>W)&(b('ymin')<N)&(b('ymax')>S)
if len(sys.argv)>6: f=f&pc.field(sys.argv[6].split('=')[0]).isin(sys.argv[6].split('=')[1].split('|'))
r=d.to_table(columns=cols,filter=f); print(r.num_rows,time.time()-t); pq.write_table(r,out)
