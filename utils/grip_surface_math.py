"""Mesh distances for fitting native finger trajectories to held surfaces."""
from pathlib import Path
import numpy as np
from build_jeanette_face import read_smd


def triangles(path):
    _,_,vertices,faces=read_smd(Path(path))
    points=np.array([v[1][0]for v in vertices])
    return np.array([points[face]for _,face in faces])


def signed_distance(point,mesh):
    point=np.asarray(point);a,b,c=mesh[:,0],mesh[:,1],mesh[:,2]
    ab=b-a;ac=c-a;normal=np.cross(ab,ac)
    n2=np.einsum('ij,ij->i',normal,normal)
    good=n2>1e-18;a,b,c,ab,ac,normal,n2=[v[good]for v in(a,b,c,ab,ac,normal,n2)]
    ap=point-a;plane=np.einsum('ij,ij->i',ap,normal)
    projection=ap-normal*(plane/n2)[:,None]
    d00=np.einsum('ij,ij->i',ab,ab);d01=np.einsum('ij,ij->i',ab,ac);d11=np.einsum('ij,ij->i',ac,ac)
    d20=np.einsum('ij,ij->i',projection,ab);d21=np.einsum('ij,ij->i',projection,ac)
    denominator=d00*d11-d01*d01
    u=(d11*d20-d01*d21)/denominator;v=(d00*d21-d01*d20)/denominator
    distance2=np.where((u>=0)&(v>=0)&(u+v<=1),plane*plane/n2,np.inf)
    for start,end in((a,b),(b,c),(c,a)):
        direction=end-start
        t=np.clip(np.einsum('ij,ij->i',point-start,direction)/np.einsum('ij,ij->i',direction,direction),0,1)
        delta=point-(start+t[:,None]*direction)
        distance2=np.minimum(distance2,np.einsum('ij,ij->i',delta,delta))
    x,y,z=a-point,b-point,c-point
    lx,ly,lz=[np.linalg.norm(q,axis=1)for q in(x,y,z)]
    determinant=np.einsum('ij,ij->i',x,np.cross(y,z))
    divisor=lx*ly*lz+np.einsum('ij,ij->i',x,y)*lz+np.einsum('ij,ij->i',y,z)*lx+np.einsum('ij,ij->i',z,x)*ly
    winding=abs(np.sum(2*np.arctan2(determinant,divisor)))/(4*np.pi)
    return float(np.sqrt(distance2.min())*(-1 if winding>.5 else 1))


if __name__=='__main__':
    # Independent analytic cube, not a copy of the distance implementation.
    p=np.array([[-1,-1,-1],[1,-1,-1],[1,1,-1],[-1,1,-1],[-1,-1,1],[1,-1,1],[1,1,1],[-1,1,1.]])
    faces=[[0,2,1],[0,3,2],[4,5,6],[4,6,7],[0,1,5],[0,5,4],[1,2,6],[1,6,5],[2,3,7],[2,7,6],[3,0,4],[3,4,7]]
    cube=p[faces]
    for point,expected in [([0,0,0],-1),([2,0,0],1),([2,2,2],3**.5),([1,0,0],0),([.5,0,0],-.5)]:
        measured=signed_distance(point,cube)
        assert abs(measured-expected)<1e-9,(point,measured,expected)
    print('Analytic mesh distance checks passed:5')
