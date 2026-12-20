import os,re,shutil,subprocess,sys,tempfile
# Mainpath modules: (src module, selftest prefix, value on full pass).
# Most <prefix>_selftest() return 1/0; fsstat/cliargs/procapi/typereg
# return their pass count, so the expected total is listed per module.
MODS=[
    ('env_main','envmain',1),
    ('flag_surface2','flagsurf2',1),
    ('literal_fast','litfast',1),
    ('mmap_main','mmapmain',1),
    ('process_main','procmain',1),
    ('signal_main','sigmain',1),
    ('stat_main','statmain',1),
    ('stream_regex','streamregex',1),
    ('swar_main','swarmain',1),
    ('type_registry2','typereg2',1),
    ('unicode_class2','uniclass2',1),
    ('unicode_fold2','unifold2',1),
    ('pcre2_exec','pcre2exec',1),
    ('pcre2_pattern','pcre2pat',1),
    ('stream_main','streammain',1),
    ('tty_main','ttymain',1),
    ('unicode_word2','uniword2',1),
    ('bench_scan','benchscan',1),
    ('type_registry3','typereg3',1),
    ('flag_alias','flagalias',1),
    ('unicode_scripts','uniscript',1),
    ('stream_context','streamctx',1),
    ('swar_pair','swarpair',1),
    ('utf8_validate','utf8val',1),
    ('line_ending','lineend',1),
    ('glob_brace2','globbrace2',1),
    ('ansi_color2','ansicolor2',1),
    ('base64_codec','b64codec',1),
    ('bitset_ops','bitsetops',1),
    ('capture_names2','capname2',1),
    ('csv_escape','csvesc',1),
    ('duration_parse','durparse',1),
    ('hash_fnv2','hashfnv2',1),
    ('hex_codec','hexcodec',1),
    ('ignore_rules2','ignrules2',1),
    ('json_escape2','jsonesc2',1),
    ('path_norm2','pathnorm2',1),
    ('queue_ops','queueops',1),
    ('regex_classes2','rxclass2',1),
    ('ring_buffer2','ringbuf2',1),
    ('semver_parse','semver',1),
    ('stack_ops','stackops',1),
    ('url_escape','urlesc',1),
]
LABEL='MAINPATH'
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
        with tempfile.TemporaryDirectory(prefix='zz_wired_') as td:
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
