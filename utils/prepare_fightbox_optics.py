"""Author a reusable brush monitor; runtime SetModel does not bind its camera RT."""
from pathlib import Path
import re,subprocess,tempfile,uuid


def prepare(root,sdk):
    path=Path(root)/'maps/fight_box.vmap';converter=Path(sdk)/'game/bin/win64/dmxconvert.exe'
    with tempfile.TemporaryDirectory(prefix='vtmbvr-scope-')as tmp:
        text=Path(tmp)/'map.vmap'
        subprocess.run([str(converter),'-i',str(path),'-o',str(text),'-oe','keyvalues2_flat'],check=True,capture_output=True)
        source=text.read_text(encoding='utf8')
        # dmxconvert can repeat the binary thumbnail prefix after the root.
        prefixes=list(re.finditer(r'^"\$prefix_element\$"\s*\n\{\n.*?^\}\s*',source,re.M|re.S))
        for match in reversed(prefixes[1:]):source=source[:match.start()]+source[match.end():]
        blocks=re.findall(r'^"([^"\n]+)"\s*\n\{\n(.*?)^\}',source,re.M|re.S)
        elements={re.search(r'"id" "elementid" "([^"]+)"',b)[1]:(t,b)for t,b in blocks
                  if re.search(r'"id" "elementid" "([^"]+)"',b)}
        if '"fightbox_scope_surface"'in source:
            props_id=next(i for i,(t,b)in elements.items()if t=='EditGameClassProps'and '"targetname" "string" "fightbox_scope_surface"'in b)
            body=elements[props_id][1]
            camera_id=next((i for i,(t,b)in elements.items()if t=='EditGameClassProps'and '"targetname" "string" "fightbox_scope_camera"'in b),None)
            if '"classname" "string" "func_brush"'in body and camera_id is None:return False
            # This entity exists only to compile a reusable model. It must not
            # allocate an auxiliary view in the non-VR tools/debug renderer.
            replacement=f'"id" "elementid" "{props_id}"\n"classname" "string" "func_brush"\n"targetname" "string" "fightbox_scope_surface"\n"StartDisabled" "string" "1"\n"solidity" "string" "1"\n'
            source=source.replace(body,replacement)
            if camera_id:
                entity_id=next(i for i,(t,b)in elements.items()if t=='CMapEntity'and '"entity_properties" "element" "'+camera_id+'"'in b)
                for id in(camera_id,entity_id):
                    t,b=elements[id];source=source.replace('"'+t+'"\n{\n'+b+'}','')
                source=re.sub(r'\s*"element" "'+entity_id+r'",?', '',source)
            text.write_text(source,encoding='utf8')
            result=subprocess.run([str(converter),'-i',str(text),'-o',str(path),'-oe','binary'],capture_output=True,text=True)
            if result.returncode:raise RuntimeError(result.stdout+result.stderr)
            return True
        mesh_id=next(i for i,(t,b)in elements.items()if t=='CMapMesh')
        graph=[]
        def visit(i):
            if i in graph:return
            graph.append(i)
            for ref in re.findall(r'"element" "([0-9a-f-]+)"',elements[i][1]):
                if ref in elements:visit(ref)
        visit(mesh_id)
        def uid(name):return str(uuid.uuid5(uuid.NAMESPACE_URL,'vtmbvr/fightbox/scope/'+name))
        mapping={i:uid(i)for i in graph}
        def array(body,name):
            m=re.search(r'"'+name+r'" "\w+_array"\s*\[(.*?)\]',body,re.S)
            return re.findall(r'"([^"\n]+)"',m[1])
        def values(body,name,kind,items):
            return re.sub(r'("'+name+r'" "'+kind+r'_array"\s*\[).*?(\])',
                lambda m:m[1]+'\n'+',\n'.join('\t\t"'+str(v)+'"'for v in items)+'\n\t'+m[2],body,flags=re.S)
        mesh=next(b for i in graph for t,b in [elements[i]]if t=='CDmePolygonMesh')
        vertices=list(map(int,array(mesh,'edgeVertexIndices')))
        data=list(map(int,array(mesh,'edgeVertexDataIndices')))
        pos=next(b for i in graph for t,b in [elements[i]]if '"semanticName" "string" "position"'in b)
        points=[list(map(float,v.split()))for v in array(pos,'data')]
        if len(points)!=8:raise ValueError('Expected a cube topology for the monitor')
        points=[[(-.006 if p[0]<0 else .006),(-.62 if p[1]<0 else .62),(-.62 if p[2]<0 else .62)]for p in points]
        uv=[None]*24
        for edge,index in enumerate(data):
            _,y,z=points[vertices[edge]];uv[index]=f'{.5+y/1.24} {.5-z/1.24}'
        added=[]
        for i in graph:
            t,b=elements[i]
            if t=='CMapMesh':
                for key,kind,value in [('origin','vector3','0 0 0'),('angles','qangle','0 0 0'),('nodeID','int','21001'),('physicsType','string','default')]:
                    b=re.sub(r'("'+key+r'" "'+kind+r'" ")[^"]*',lambda m:m[1]+value,b)
            elif t=='CDmePolygonMesh':b=values(b,'materials','string',['materials/dev/vr_func_monitor_clean.vmat'])
            elif '"semanticName" "string" "position"'in b:b=values(b,'data','vector3',[' '.join(map(str,p))for p in points])
            elif '"semanticName" "string" "texcoord"'in b:b=values(b,'data','vector2',uv)
            elif '"semanticName" "string" "materialindex"'in b:b=values(b,'data','int',[0]*len(array(b,'data')))
            for old,new in mapping.items():b=b.replace(old,new)
            added.append('"'+t+'"\n{\n'+b+'}\n')
        def entity(name,cls,node,properties,children=()):
            id=uid(name);props=uid(name+'-props')
            added.append('"CMapEntity"\n{\n'+f'"id" "elementid" "{id}"\n"origin" "vector3" "0 0 0"\n"angles" "qangle" "0 0 0"\n"scales" "vector3" "1 1 1"\n"nodeID" "int" "{node}"\n'+
                '"children" "element_array" [ '+', '.join('"element" "'+i+'"'for i in children)+f' ]\n"entity_properties" "element" "{props}"\n}}\n')
            added.append('"EditGameClassProps"\n{\n'+f'"id" "elementid" "{props}"\n"classname" "string" "{cls}"\n"targetname" "string" "{name}"\n'+
                '\n'.join('"'+k+'" "string" "'+str(v)+'"'for k,v in properties.items())+'\n}\n')
            return id
        monitor=entity('fightbox_scope_surface','func_brush',21003,dict(StartDisabled=1,solidity=1),[mapping[mesh_id]])
        world=next((t,b)for t,b in blocks if t=='CMapWorld');b=world[1]
        b=re.sub(r'("children" "element_array"\s*\[)',lambda m:m[1]+'\n"element" "'+monitor+'",',b,count=1)
        source=source.replace(world[1],b)+'\n'+'\n'.join(added)
        text.write_text(source,encoding='utf8')
        result=subprocess.run([str(converter),'-i',str(text),'-o',str(path),'-oe','binary'],capture_output=True,text=True)
        if result.returncode:raise RuntimeError(result.stdout+result.stderr)
    return True
