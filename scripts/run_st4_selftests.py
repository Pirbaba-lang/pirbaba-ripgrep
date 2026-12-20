import glob,os,re,subprocess,sys
bin=sys.argv[1]
mods=sorted(glob.glob('src/st4_*.prr'))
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
        checks=re.findall(r'kaj ([a-z0-9_]*_check_[a-z0-9_]*)\(\)',open(f).read())
        body=''.join(f' dhoro bodlano r{i}: songkhya = 0; onirapod {{ r{i} = {c}(); }} dhoro p{i}: songkhya = chhapao("{c}="); dhoro q{i}: songkhya = songkhya_chhapao(r{i}); dhoro s{i}: songkhya = chhapao_line("");' for i,c in enumerate(checks))
        code=f'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar {name};\nkaj mul() -> songkhya {{{body} ferot 42; }}\n'
        open('src/zz_check.prr','w').write(code)
        r2=subprocess.run([bin,'build','src/zz_check.prr','/tmp/zz_diag_bin'],capture_output=True,text=True,env={**os.environ})
        if r2.returncode==0:
            r3=subprocess.run(['/tmp/zz_diag_bin'],capture_output=True,text=True,timeout=30)
            print(r3.stdout);print('diag exit',r3.returncode)
        else:
            print('diag compile fail',(r2.stdout+r2.stderr)[:500])
try:os.remove('src/zz_check.prr')
except:pass
print(f'ST4 SELFTEST {passed}/{len(mods)}')
sys.exit(0 if not failed else 1)
