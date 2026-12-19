import re,subprocess,sys,os
bin=sys.argv[1]
main=open('src/main.prr').read().splitlines()
mods=[re.match(r'byabohar ([a-z0-9_]+);',l).group(1) for l in main if re.match(r'byabohar ([a-z0-9_]+);',l)]
# prefix compile: modules up to i + mul
lo=0
for i in range(len(mods)):
    code=''.join(f'byabohar {m};\n' for m in mods[:i+1])+'kaj mul() -> songkhya { ferot 42; }\n'
    open('src/zz_check.prr','w').write(code)
    r=subprocess.run([bin,'build','src/zz_check.prr','/tmp/zz_bin'],capture_output=True,text=True,env={**os.environ})
    if r.returncode!=0:
        print('PREFIX FAIL',i,mods[i],flush=True)
        print((r.stdout+r.stderr)[:500],flush=True)
        break
else:
    print('ALL PREFIX PASS',len(mods),flush=True)
try:os.remove('src/zz_check.prr')
except:pass
