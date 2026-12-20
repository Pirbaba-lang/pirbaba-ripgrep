import os,re,shutil,subprocess,sys,tempfile
# Step 5 feature batch3 modules: (src module, selftest prefix, value on full pass).
# Most <prefix>_selftest() return 1/0; caprep/inflag/jsonstat/dbgtrace/
# hyper2/engsel return their pass count, so the expected total is listed
# per module (same convention as run_wired_selftests.py).
MODS=[
    ('capture_replace','caprep',18),
    ('inline_flags','inflag',18),
    ('json_stats','jsonstat',10),
    ('binary_notice','binnotice',10),
    ('passthru_mode','passthru',1),
    ('null_data','nulldata',1),
    ('one_filesystem','onefs',1),
    ('mmap_flag','mmapflag',1),
    ('buffered_out','bufout',1),
    ('debug_trace','dbgtrace',16),
    ('separator_flags','sepflag',1),
    ('unrestricted_mode','unrestr',1),
    ('encoding_detect','encdet',1),
    ('stats_report','statsrep',1),
    ('config_file','cfgfile',1),
    ('hyperlink_fmt2','hyper2',12),
    ('engine_select','engsel',12),
    ('word_boundary2','wb2',12),
    ('crlf_mode','crlfmode',1),
    ('glob_brace','globbrace',1),
]
LABEL='FEATURE'
BUILD_TIMEOUT=120
RUN_TIMEOUT=30

def run(cmd,timeout):
    """(returncode, combined output); returncode None on timeout/spawn error."""
    try:
        r=subprocess.run(cmd,capture_output=True,text=True,errors='replace',timeout=timeout)
        return r.returncode,r.stdout+r.stderr
    except subprocess.TimeoutExpired as e:
        out=(e.stdout or b'').decode(errors='replace') if isinstance(e.stdout,bytes) else (e.stdout or '')
        return None,out+f'timeout after {timeout}s'
    except OSError as e:
        return None,str(e)

def main():
    if len(sys.argv)!=2:
        print(f'usage: run_{LABEL.lower()}_selftests.py <pirbaba-binary>',file=sys.stderr)
        print(f'{LABEL} SELFTEST 0/{len(MODS)}')
        return 1
    compiler=sys.argv[1]
    if '/' in compiler:
        compiler=os.path.abspath(compiler)
    # src/<module>.prr paths are repo-relative; anchor to this script's repo
    # so the runner works from any cwd (compiler path made absolute first).
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    if not shutil.which(compiler):
        print('FAIL compiler not executable:',compiler)
        print(f'{LABEL} SELFTEST 0/{len(MODS)}')
        return 1
    # Per-process check file: parallel runs must not clobber each other, and
    # a pre-existing src/zz_check.prr must never be overwritten/deleted.
    check_src=f'src/zz_check_{os.getpid()}.prr'
    passed=0;failed=[]
    try:
        # Fresh temp dir per run, one output path per module: a build that
        # produces nothing can never re-run a stale binary into a false PASS.
        with tempfile.TemporaryDirectory(prefix='zz_feature_') as td:
            for name,prefix,expected in MODS:
                f=f'src/{name}.prr'
                if not os.path.exists(f):
                    print('FAIL missing',name);failed.append(name);continue
                out=os.path.join(td,name)
                code=f'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar {name};\nkaj mul() -> songkhya {{ dhoro bodlano r: songkhya = 0; onirapod {{ r = {prefix}_selftest(); }} jodi r == {expected} {{ ferot 42; }} ferot 1; }}\n'
                with open(check_src,'w') as fh:
                    fh.write(code)
                rc,output=run([compiler,'build',check_src,out],BUILD_TIMEOUT)
                if rc!=0:
                    print('FAIL compile',name,output[:500]);failed.append(name);continue
                if not os.path.isfile(out):
                    print('FAIL compile',name,'no output produced');failed.append(name);continue
                rc,output=run([out],RUN_TIMEOUT)
                if rc==42:
                    passed+=1;print('PASS',name);continue
                print('FAIL run',name,'exit',rc,'expected selftest',expected)
                if output.strip():
                    print(output[:500])
                failed.append(name)
                # Diagnostic only (verdict already recorded): print the actual
                # selftest value and each *_check_*() result.
                with open(f,errors='replace') as fh:
                    checks=list(dict.fromkeys(re.findall(r'kaj ([a-z0-9_]*_check_[a-z0-9_]*)\(\)',fh.read())))
                body=f' dhoro bodlano r: songkhya = 0; onirapod {{ r = {prefix}_selftest(); }} dhoro p: songkhya = chhapao("{prefix}_selftest="); dhoro q: songkhya = songkhya_chhapao(r); dhoro s: songkhya = chhapao_line("");'
                body+=''.join(f' dhoro bodlano r{i}: songkhya = 0; onirapod {{ r{i} = {c}(); }} dhoro p{i}: songkhya = chhapao("{c}="); dhoro q{i}: songkhya = songkhya_chhapao(r{i}); dhoro s{i}: songkhya = chhapao_line("");' for i,c in enumerate(checks))
                code=f'byabohar alloc;\nbyabohar io;\nbyabohar string;\nbyabohar {name};\nkaj mul() -> songkhya {{{body} ferot 42; }}\n'
                with open(check_src,'w') as fh:
                    fh.write(code)
                diag_out=os.path.join(td,name+'_diag')
                rc,output=run([compiler,'build',check_src,diag_out],BUILD_TIMEOUT)
                if rc==0 and os.path.isfile(diag_out):
                    rc,output=run([diag_out],RUN_TIMEOUT)
                    print(output,end='' if output.endswith('\n') else '\n')
                    print('diag exit',rc)
                else:
                    print('diag compile fail',output[:500])
    finally:
        try:
            os.remove(check_src)
        except OSError:
            pass
    print(f'{LABEL} SELFTEST {passed}/{len(MODS)}')
    return 0 if not failed and passed==len(MODS) else 1

if __name__=='__main__':
    sys.exit(main())
