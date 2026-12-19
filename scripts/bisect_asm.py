import re,subprocess,sys,os
bin=sys.argv[1]
for fname in ['src/iobuf.prr','src/st_itoa.prr']:
    src=open(fname).read()
    # split top-level functions
    parts=re.split(r'\n(?=onirapod kaj )',src)
    fns=[]
    for p in parts:
        m=re.match(r'onirapod kaj ([a-z_0-9]+)\(([^)]*)\)',p)
        if m: fns.append((m.group(1),m.group(2),p))
    names={n for n,_,_ in fns}
    for name,params,body in fns:
        stubs=[]
        for other,oparams,_ in fns:
            if other==name: continue
            if re.search(r'\b'+other+r'\s*\(',body):
                ps=[x.strip() for x in oparams.split(',') if x.strip()]
                stubs.append(f'onirapod kaj {other}({oparams}) -> songkhya {{ ferot 0; }}')
        code='byabohar alloc;\nbyabohar io;\nbyabohar string;\n'+'\n'.join(stubs)+'\n'+body+'\nkaj mul() -> songkhya { ferot 42; }\n'
        open('src/zz_check.prr','w').write(code)
        r=subprocess.run([bin,'build','src/zz_check.prr','/tmp/zz_bin'],capture_output=True,text=True,env={**os.environ})
        status='PASS' if r.returncode==0 else 'FAIL'
        err=[l for l in (r.stdout+r.stderr).split('\n') if 'EN:' in l or 'error at' in l]
        print(fname,name,status,err[:2],flush=True)
    try: os.remove('src/zz_check.prr')
    except: pass
