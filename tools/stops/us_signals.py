import pyarrow.parquet as pq,shapely,numpy as np,pickle,collections,math,sys,array
from scipy.spatial import cKDTree; from scipy.sparse import coo_matrix; from scipy.sparse.csgraph import connected_components
us=[shapely.from_wkb(u['geometry']) for u in pq.read_table('us.pq').to_pylist() if u['country']=='US' and u['is_land']]
q=shapely.simplify(max(us,key=lambda q:q.area),.002); shapely.prepare(q)
g=shapely.from_wkb(pq.read_table('us_sig.pq',columns=['geometry'])['geometry'].to_numpy(zero_copy_only=False)); g=shapely.centroid(g)
x,y=shapely.get_x(g),shapely.get_y(g); m=shapely.contains_xy(q,x,y); x,y=x[m],y[m]; print('nodes',len(x))
r=np.radians; P=np.c_[np.cos(r(y))*np.cos(r(x)),np.cos(r(y))*np.sin(r(x)),np.sin(r(y))]*6371000
e=cKDTree(P).query_pairs(45,output_type='ndarray'); n,l=connected_components(coo_matrix((np.ones(len(e)),(e[:,0],e[:,1])),shape=(len(P),)*2),directed=False)
c=np.bincount(l); X=np.bincount(l,x)/c; Y=np.bincount(l,y)/c; print('intersections',n,'largest cluster',c.max(),'clusters>12',(c>12).sum())
o=np.argsort(np.round(Y*1e5),kind='stable'); la=array.array('i',[int(v) for v in np.round(Y[o]*1e5)]); lo=array.array('i',[int(v) for v in np.round(X[o]*1e5)])
open(sys.argv[1]+'/signals.us.bin','wb').write(array.array('I',[n]).tobytes()+la.tobytes()+lo.tobytes()+bytes(n))
