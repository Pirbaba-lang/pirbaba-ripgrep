import glob,os,subprocess,sys
bin=sys.argv[1]
mods=sorted(glob.glob('src/st3_*.prr'))
passed=0;failed=[]
for f in mods:
    name=os.path.basename(f)[:-4]
    code=f'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar {name};\nkaj mul() -> songkhya {{ dhoro bodlano r: songkhya = 0; onirapod {{ r = {name}(); }} jodi r == 1 {{ ferot 42; }} ferot 1; }}\n'
    open('src/zz_check.prr','w').write(code)
    r=subprocess.run([bin,'build','src/zz_check.prr','/tmp/zz_selftest_bin'],capture_output=True,text=True,env={**os.environ})
    if r.returncode!=0:
        print('FAIL compile',name,(r.stdout+r.stderr)[:500]);failed.append(name);continue
    r=subprocess.run(['/tmp/zz_selftest_bin'],capture_output=True,text=True,timeout=30)
    if r.returncode==42:
        passed+=1;print('PASS',name)
    else:
        print('FAIL run',name,'exit',r.returncode);failed.append(name)
try:os.remove('src/zz_check.prr')
except:pass
print(f'ST3 SELFTEST {passed}/{len(mods)}')
sys.exit(0 if not failed else 1)
