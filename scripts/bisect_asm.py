import re,subprocess,sys,os
bin=sys.argv[1]
files=sys.argv[2:]
for fname in files:
    src=open(fname).read()
    parts=re.split(r'\n(?=(?:onirapod\s+)?kaj\s+)',src)
    fns=[]
    for p in parts:
        m=re.match(r'(?:onirapod\s+)?kaj\s+([a-z_0-9]+)\s*\(([^)]*)\)\s*->\s*([^\{]+)\{',p)
        if m: fns.append((m.group(1),m.group(2),m.group(3).strip(),p))
    for name,params,ret,body in fns:
        stubs=[]
        for other,oparams,oret,_ in fns:
            if other==name: continue
            if re.search(r'\b'+other+r'\s*\(',body):
                stubs.append(f'onirapod kaj {other}({oparams}) -> {oret} {{ ferot 0; }}')
        code='byabohar alloc;\nbyabohar io;\nbyabohar string;\n'+'\n'.join(stubs)+'\n'+body+'\nkaj mul() -> songkhya { ferot 42; }\n'
        open('src/zz_check.prr','w').write(code)
        r=subprocess.run([bin,'build','src/zz_check.prr','/tmp/zz_bin'],capture_output=True,text=True,env={**os.environ})
        status='PASS' if r.returncode==0 else 'FAIL'
        err=[l for l in (r.stdout+r.stderr).split('\n') if 'EN:' in l or 'error at' in l]
        print(fname,name,status,err[:2],flush=True)
    try: os.remove('src/zz_check.prr')
    except: pass
