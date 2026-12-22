#!/bin/sh
# verify_types.sh -- Step 6 + Step 11 depth file-type verification: -t / -T /
# --type-list only (custom --type-add/--type-clear are out of
# scope here; registry-vs-rg subset is wired_type_diff.sh).
#
# Pins the docs/step3/types.md contract, cross-checked against
# rg 14.1.0: repeatable -t/--type and -T/--type-not in one
# ordered list (last matching selection wins; unmatched files
# are out if any -t is present, in if only -T), attached and
# =-joined values, bundled shorts (-nt, and -tn meaning type
# "n"), basename-only case-sensitive matching (upper.RS is not
# rust, dir.rs/inner.txt is txt), exact-name types (Makefile/
# makefile, Dockerfile, CMakeLists.txt, Cargo.lock in both
# toml and lock, composer.lock in json and lock, Gemfile in
# ruby), the python alias and the pirbaba extension type,
# -t all / -T all as recognised/unrecognised, explicit-file
# and stdin bypass, -l/-c/-n/--files composition, unknown-type
# errors (exit 2, empty stdout, stderr naming the type), and
# --type-list shape (sorted unique "name: globs" lines, no
# "all", every listed name selectable, pattern ignored, bad
# flag or unknown -t alongside still exit 2).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh
#   sh scripts/verify_types.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: matches print "path:text" ("path:lineno:text"
# with -n, "path:count" with -c, paths with -l/--files), stdin
# prints bare text; exit 0 match / 1 no match / 2 error;
# stderr empty on match and no-match. Directory-walk order is
# not pinned: expected sets are compared sorted.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY TYPES <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_types: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_types.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_types: PRG binary not executable: $PRG" >&2
            echo "VERIFY TYPES 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_types: PRG binary not found: $PRG" >&2
            echo "VERIFY TYPES 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-types.XXXXXX") || {
    echo "FAIL verify_types: cannot create temp dir" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_types: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: every file contains "needle x"; tree/a.rs has a
# second needle line so -c counts are distinguishable.
# Unrecognised by the shipped registry (208 types: rg 14.1.0
# 203 + gitignore/pirbaba/proto/rb/vue extensions): noext,
# upper.RS (case-sensitive globs). data.jsonl is jsonl (Step
# 11), not json. Every other corpus file is recognised by at
# least one type, so -t all is ALL_PATHS minus those three.
ALL_PATHS='tree/BUILD
tree/CMakeLists.txt
tree/COPYING
tree/Cargo.lock
tree/Dockerfile
tree/Gemfile
tree/LICENSE
tree/Makefile
tree/Projectfile
tree/README
tree/WORKSPACE
tree/a.1
tree/a.1m
tree/a.F
tree/a.R
tree/a.Rmd
tree/a.S
tree/a.Z
tree/a.ac
tree/a.adb
tree/a.adoc
tree/a.ads
tree/a.agda
tree/a.aidl
tree/a.asciidoc
tree/a.ascx
tree/a.asm
tree/a.aspx
tree/a.ats
tree/a.auto.tfvars
tree/a.avdl
tree/a.avsc
tree/a.awk
tree/a.bash
tree/a.bat
tree/a.bb
tree/a.bbappend
tree/a.bib
tree/a.bp
tree/a.br
tree/a.bst
tree/a.bz2
tree/a.bzl
tree/a.cabal
tree/a.carp
tree/a.cbor
tree/a.ceylon
tree/a.cfg
tree/a.cjs
tree/a.clj
tree/a.cljs
tree/a.cmd
tree/a.cml
tree/a.coffee
tree/a.conf
tree/a.cr
tree/a.creole
tree/a.cs
tree/a.cshtml
tree/a.csproj
tree/a.css
tree/a.csv
tree/a.cts
tree/a.cu
tree/a.cuh
tree/a.d
tree/a.dart
tree/a.dats
tree/a.def
tree/a.dhall
tree/a.did
tree/a.diff
tree/a.dita
tree/a.dts
tree/a.dvc
tree/a.ebuild
tree/a.eclass
tree/a.edn
tree/a.eex
tree/a.ejs
tree/a.el
tree/a.elm
tree/a.eps
tree/a.erb
tree/a.erl
tree/a.ex
tree/a.f
tree/a.f90
tree/a.fbs
tree/a.fidl
tree/a.fish
tree/a.fnl
tree/a.fs
tree/a.fsx
tree/a.fut
tree/a.gap
tree/a.gd
tree/a.gn
tree/a.gni
tree/a.go
tree/a.gpr
tree/a.gradle
tree/a.graphql
tree/a.graphqls
tree/a.groovy
tree/a.gz
tree/a.ha
tree/a.haml
tree/a.hbs
tree/a.hrl
tree/a.hs
tree/a.htm
tree/a.html
tree/a.hy
tree/a.i
tree/a.idl
tree/a.idr
tree/a.ily
tree/a.inc
tree/a.ini
tree/a.ipynb
tree/a.j2
tree/a.janet
tree/a.java
tree/a.jinja
tree/a.jl
tree/a.js
tree/a.jsx
tree/a.k
tree/a.kt
tree/a.kts
tree/a.lagda
tree/a.lean
tree/a.less
tree/a.lhs
tree/a.lidr
tree/a.lisp
tree/a.livemd
tree/a.log
tree/a.lua
tree/a.ly
tree/a.lz4
tree/a.lzma
tree/a.m
tree/a.m4
tree/a.mako
tree/a.mao
tree/a.markdown
tree/a.mdx
tree/a.min.js
tree/a.mint
tree/a.mjs
tree/a.ml
tree/a.mli
tree/a.mm
tree/a.mo
tree/a.mts
tree/a.nim
tree/a.nimble
tree/a.nix
tree/a.org
tree/a.org_archive
tree/a.pas
tree/a.patch
tree/a.pdf
tree/a.php
tree/a.phtml
tree/a.pl
tree/a.pm
tree/a.po
tree/a.pod
tree/a.pp
tree/a.pri
tree/a.pro
tree/a.properties
tree/a.proto
tree/a.ps1
tree/a.psql
tree/a.purs
tree/a.pxd
tree/a.qml
tree/a.r
tree/a.raku
tree/a.rakumod
tree/a.rdoc
tree/a.re
tree/a.red
tree/a.res
tree/a.rkt
tree/a.robot
tree/a.rs
tree/a.rst
tree/a.s
tree/a.sass
tree/a.sbt
tree/a.sc
tree/a.scala
tree/a.scss
tree/a.service
tree/a.sh
tree/a.sig
tree/a.slim
tree/a.sln
tree/a.sml
tree/a.sol
tree/a.soy
tree/a.spark
tree/a.spec
tree/a.sql
tree/a.styl
tree/a.sv
tree/a.svg
tree/a.swift
tree/a.t
tree/a.taskpaper
tree/a.tbz2
tree/a.tcl
tree/a.tex
tree/a.texi
tree/a.textile
tree/a.tf
tree/a.tgz
tree/a.thrift
tree/a.timer
tree/a.tpl
tree/a.ts
tree/a.tsx
tree/a.twig
tree/a.txz
tree/a.usd
tree/a.usda
tree/a.v
tree/a.vala
tree/a.vb
tree/a.vcl
tree/a.vhd
tree/a.vim
tree/a.vsh
tree/a.vue
tree/a.wiki
tree/a.xml
tree/a.xsd
tree/a.xz
tree/a.y
tree/a.yaml
tree/a.yang
tree/a.yml
tree/a.zig
tree/a.zsh
tree/a.zst
tree/a.zstd
tree/alire.toml
tree/build.cmake
tree/c.py
tree/code.prr
tree/composer.lock
tree/conf.toml
tree/d.pyi
tree/data.jsonl
tree/dev.Dockerfile
tree/dir.rs/inner.txt
tree/docker-compose.dev.yml
tree/docker-compose.yml
tree/e.txt
tree/f.md
tree/g.json
tree/gem.rb
tree/gradlew
tree/makefile
tree/meson.build
tree/meson.options
tree/mkfile
tree/noext
tree/sub/b.rs
tree/terraform.tfvars
tree/unknown.zzz
tree/upper.RS
tree/x.c
tree/x.cpp
tree/x.h
tree/x.hpp'
printf '%s\n' "$ALL_PATHS" | while IFS= read -r _f; do
    mkdir -p "$tmp/$(dirname -- "$_f")"
    printf 'needle x\n' >"$tmp/$_f"
done
printf 'needle x\nneedle y\n' >"$tmp/tree/a.rs"
for _f in tree/a.rs tree/sub/b.rs tree/c.py tree/Makefile \
    tree/unknown.zzz tree/upper.RS tree/dir.rs/inner.txt; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "FAIL verify_types: corpus fixture missing/empty: $_f" >&2
        echo "VERIFY TYPES 0/1"
        exit 1
    fi
done
# Extension type gitignore matches only dotfiles, which the
# walk hides by default; keep them out of ALL_PATHS (they
# would also act as ignore rules) and probe with --hidden.
mkdir -p "$tmp/hid"
printf 'needle x\n' >"$tmp/hid/.gitignore"
printf 'needle x\n' >"$tmp/hid/.ignore"
printf 'needle x\n' >"$tmp/hid/a.rs"
cd "$tmp" || {
    echo "FAIL verify_types: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY TYPES 0/1"
    exit 1
}

pass=0
fail=0

report_fail() {
    echo "FAIL verify_types/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    head -c 4096 "$tmp/exp"
    echo "--- actual stdout ---"
    head -c 4096 "$tmp/out"
    echo "--- actual stderr ---"
    head -c 4096 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

# check_sorted <name> <want-exit> <args...>
# Expected stdout is already in "$tmp/exp"; both sides sorted
# before a byte-exact compare, stderr must be empty.
check_sorted() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.sorted"
    LC_ALL=C sort "$tmp/out" >"$tmp/out.sorted"
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp.sorted" "$tmp/out.sorted"; then
        echo "PASS verify_types/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" "$_want" "$_code"
    fi
}

# check_error <name> <stderr-needle> <args...>
# Exit 2, empty stdout, non-empty stderr containing the needle
# (empty needle: only exit/stdout/non-empty stderr are pinned).
check_error() {
    _name=$1
    _needle=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'error naming: %s\n' "$_needle" >"$tmp/exp"
    _ok=1
    [ "$_code" -eq 2 ] || _ok=0
    [ ! -s "$tmp/out" ] || _ok=0
    [ -s "$tmp/err" ] || _ok=0
    if [ -n "$_needle" ]; then
        grep -F -q -- "$_needle" "$tmp/err" || _ok=0
    fi
    if [ "$_ok" -eq 1 ]; then
        echo "PASS verify_types/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" 2 "$_code"
    fi
}

# exp_paths <path...>: expected set is exactly these paths.
exp_paths() {
    : >"$tmp/exp"
    for _p in "$@"; do
        printf '%s\n' "$_p" >>"$tmp/exp"
    done
}

# exp_all_except <path...>: every corpus path except these.
exp_all_except() {
    printf '%s\n' "$ALL_PATHS" >"$tmp/exp"
    for _p in "$@"; do
        grep -v -x -F -- "$_p" "$tmp/exp" >"$tmp/exp.tmp"
        mv "$tmp/exp.tmp" "$tmp/exp"
    done
}

# --- -t core: whitelist, union, value forms ---------------------------
# upper.RS (case) and dir.rs/inner.txt (directory component)
# must not leak into rust.
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_rust 0 -t rust -l needle tree
exp_paths tree/c.py tree/d.pyi
check_sorted t_py_pyi 0 -t py -l needle tree
exp_paths tree/a.rs tree/sub/b.rs tree/c.py tree/d.pyi
check_sorted t_union_rust_py 0 -t rust -t py -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_long_eq 0 --type=rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_attached 0 -trust -l needle tree
printf 'tree/a.rs:1:needle x\ntree/a.rs:2:needle y\ntree/sub/b.rs:1:needle x\n' \
    >"$tmp/exp"
check_sorted t_bundled_n 0 -nt rust needle tree
printf 'tree/a.rs:needle x\ntree/a.rs:needle y\ntree/sub/b.rs:needle x\n' \
    >"$tmp/exp"
check_sorted t_normal_output 0 -t rust needle tree
printf 'tree/a.rs:2\ntree/sub/b.rs:1\n' >"$tmp/exp"
check_sorted t_count 0 -c -t rust needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_files_mode 0 --files -t rust tree
: >"$tmp/exp"
check_sorted t_no_match_pattern 1 -t rust zzz_no_such_needle tree

# --- -t registry: overlaps, exact names, aliases ----------------------
exp_paths tree/x.c tree/x.h
check_sorted t_c 0 -t c -l needle tree
# x.h is cpp too (*.[ChH]); x.c is not.
exp_paths tree/x.cpp tree/x.h tree/x.hpp
check_sorted t_cpp 0 -t cpp -l needle tree
exp_paths tree/Makefile tree/makefile
check_sorted t_make 0 -t make -l needle tree
exp_paths tree/Dockerfile tree/dev.Dockerfile
check_sorted t_docker 0 -t docker -l needle tree
exp_paths tree/CMakeLists.txt tree/build.cmake
check_sorted t_cmake 0 -t cmake -l needle tree
exp_paths tree/CMakeLists.txt tree/dir.rs/inner.txt tree/e.txt
check_sorted t_txt 0 -t txt -l needle tree
exp_paths tree/Cargo.lock tree/alire.toml tree/conf.toml
check_sorted t_toml_cargo_lock 0 -t toml -l needle tree
exp_paths tree/Cargo.lock tree/composer.lock
check_sorted t_lock 0 -t lock -l needle tree
# composer.lock is json; data.jsonl is not.
exp_paths tree/composer.lock tree/g.json
check_sorted t_json 0 -t json -l needle tree
exp_paths tree/Gemfile tree/gem.rb
check_sorted t_ruby 0 -t ruby -l needle tree
exp_paths tree/c.py tree/d.pyi
check_sorted t_python_alias 0 -t python -l needle tree
exp_paths tree/code.prr
check_sorted t_pirbaba_prr 0 -t pirbaba -l needle tree

# --- Step 11 registry depth: rg 14.1.0 types + extensions -----
# Expected sets are the basename-glob matches of each type
# over the corpus above (overlaps included: a.vue is js and
# vue, gem.rb is puppet/rb/ruby, x.h is c/cpp/h/objc/objcpp/sv).
exp_paths tree/a.adb tree/a.ads
check_sorted t_ada 0 -t ada -l needle tree
exp_paths tree/a.agda tree/a.lagda
check_sorted t_agda 0 -t agda -l needle tree
exp_paths tree/alire.toml
check_sorted t_alire 0 -t alire -l needle tree
exp_paths tree/a.S tree/a.asm tree/a.s
check_sorted t_asm 0 -t asm -l needle tree
exp_paths tree/a.awk
check_sorted t_awk 0 -t awk -l needle tree
exp_paths tree/a.bat
check_sorted t_bat 0 -t bat -l needle tree
exp_paths tree/a.bat
check_sorted t_batch 0 -t batch -l needle tree
exp_paths tree/BUILD tree/WORKSPACE tree/a.bzl
check_sorted t_bazel 0 -t bazel -l needle tree
exp_paths tree/a.bb tree/a.bbappend tree/a.conf tree/a.inc
check_sorted t_bitbake 0 -t bitbake -l needle tree
exp_paths tree/a.clj tree/a.cljs
check_sorted t_clojure 0 -t clojure -l needle tree
exp_paths tree/a.bat tree/a.cmd
check_sorted t_cmd 0 -t cmd -l needle tree
exp_paths tree/a.cfg tree/a.conf tree/a.ini
check_sorted t_config 0 -t config -l needle tree
exp_paths tree/Projectfile tree/a.cr
check_sorted t_crystal 0 -t crystal -l needle tree
exp_paths tree/a.cs
check_sorted t_cs 0 -t cs -l needle tree
exp_paths tree/a.cs
check_sorted t_csharp 0 -t csharp -l needle tree
exp_paths tree/a.csv
check_sorted t_csv 0 -t csv -l needle tree
exp_paths tree/a.cu tree/a.cuh
check_sorted t_cuda 0 -t cuda -l needle tree
exp_paths tree/a.d
check_sorted t_d 0 -t d -l needle tree
exp_paths tree/a.dts
check_sorted t_devicetree 0 -t devicetree -l needle tree
exp_paths tree/a.diff tree/a.patch
check_sorted t_diff 0 -t diff -l needle tree
exp_paths tree/docker-compose.dev.yml tree/docker-compose.yml
check_sorted t_dockercompose 0 -t dockercompose -l needle tree
exp_paths tree/a.dts
check_sorted t_dts 0 -t dts -l needle tree
exp_paths tree/a.eex tree/a.ex tree/a.livemd
check_sorted t_elixir 0 -t elixir -l needle tree
exp_paths tree/a.elm
check_sorted t_elm 0 -t elm -l needle tree
exp_paths tree/a.erb
check_sorted t_erb 0 -t erb -l needle tree
exp_paths tree/a.erl tree/a.hrl
check_sorted t_erlang 0 -t erlang -l needle tree
exp_paths tree/a.F tree/a.f tree/a.f90
check_sorted t_fortran 0 -t fortran -l needle tree
exp_paths tree/a.fs tree/a.fsx
check_sorted t_fsharp 0 -t fsharp -l needle tree
exp_paths tree/a.go
check_sorted t_go 0 -t go -l needle tree
exp_paths tree/a.gradle tree/gradlew
check_sorted t_gradle 0 -t gradle -l needle tree
exp_paths tree/a.graphql tree/a.graphqls
check_sorted t_graphql 0 -t graphql -l needle tree
exp_paths tree/a.gradle tree/a.groovy
check_sorted t_groovy 0 -t groovy -l needle tree
exp_paths tree/a.gz tree/a.tgz
check_sorted t_gzip 0 -t gzip -l needle tree
exp_paths tree/x.h tree/x.hpp
check_sorted t_h 0 -t h -l needle tree
exp_paths tree/a.hs tree/a.lhs
check_sorted t_haskell 0 -t haskell -l needle tree
exp_paths tree/a.hs tree/a.lhs
check_sorted t_hs 0 -t hs -l needle tree
exp_paths tree/a.ejs tree/a.htm tree/a.html
check_sorted t_html 0 -t html -l needle tree
exp_paths tree/a.java tree/a.properties
check_sorted t_java 0 -t java -l needle tree
exp_paths tree/a.jl
check_sorted t_jl 0 -t jl -l needle tree
exp_paths tree/a.cjs tree/a.js tree/a.jsx tree/a.min.js tree/a.mjs tree/a.vue
check_sorted t_js 0 -t js -l needle tree
exp_paths tree/data.jsonl
check_sorted t_jsonl 0 -t jsonl -l needle tree
exp_paths tree/a.jl
check_sorted t_julia 0 -t julia -l needle tree
exp_paths tree/a.ipynb
check_sorted t_jupyter 0 -t jupyter -l needle tree
exp_paths tree/a.kt tree/a.kts
check_sorted t_kotlin 0 -t kotlin -l needle tree
exp_paths tree/a.less
check_sorted t_less 0 -t less -l needle tree
exp_paths tree/COPYING tree/LICENSE
check_sorted t_license 0 -t license -l needle tree
exp_paths tree/a.el tree/a.jl tree/a.lisp tree/a.sc
check_sorted t_lisp 0 -t lisp -l needle tree
exp_paths tree/a.log
check_sorted t_log 0 -t log -l needle tree
exp_paths tree/a.1 tree/a.1m
check_sorted t_man 0 -t man -l needle tree
exp_paths tree/a.markdown tree/a.mdx tree/f.md
check_sorted t_markdown 0 -t markdown -l needle tree
exp_paths tree/a.markdown tree/a.mdx tree/f.md
check_sorted t_md 0 -t md -l needle tree
exp_paths tree/meson.build tree/meson.options
check_sorted t_meson 0 -t meson -l needle tree
exp_paths tree/a.min.js
check_sorted t_minified 0 -t minified -l needle tree
exp_paths tree/mkfile
check_sorted t_mk 0 -t mk -l needle tree
exp_paths tree/a.ml
check_sorted t_ml 0 -t ml -l needle tree
exp_paths tree/a.csproj tree/a.sln
check_sorted t_msbuild 0 -t msbuild -l needle tree
exp_paths tree/a.nim tree/a.nimble
check_sorted t_nim 0 -t nim -l needle tree
exp_paths tree/a.nix
check_sorted t_nix 0 -t nix -l needle tree
exp_paths tree/a.m tree/x.h
check_sorted t_objc 0 -t objc -l needle tree
exp_paths tree/a.mm tree/x.h
check_sorted t_objcpp 0 -t objcpp -l needle tree
exp_paths tree/a.ml tree/a.mli
check_sorted t_ocaml 0 -t ocaml -l needle tree
exp_paths tree/a.org tree/a.org_archive
check_sorted t_org 0 -t org -l needle tree
exp_paths tree/BUILD
check_sorted t_pants 0 -t pants -l needle tree
exp_paths tree/a.inc tree/a.pas tree/a.pp
check_sorted t_pascal 0 -t pascal -l needle tree
exp_paths tree/a.pdf
check_sorted t_pdf 0 -t pdf -l needle tree
exp_paths tree/a.pl tree/a.pm tree/a.t
check_sorted t_perl 0 -t perl -l needle tree
exp_paths tree/a.php tree/a.phtml
check_sorted t_php 0 -t php -l needle tree
exp_paths tree/a.pl tree/a.pro
check_sorted t_prolog 0 -t prolog -l needle tree
exp_paths tree/a.proto
check_sorted t_proto 0 -t proto -l needle tree
exp_paths tree/a.proto
check_sorted t_protobuf 0 -t protobuf -l needle tree
exp_paths tree/a.ps1
check_sorted t_ps 0 -t ps -l needle tree
exp_paths tree/a.erb tree/a.pp tree/gem.rb
check_sorted t_puppet 0 -t puppet -l needle tree
exp_paths tree/a.pri tree/a.pro
check_sorted t_qmake 0 -t qmake -l needle tree
exp_paths tree/a.R tree/a.Rmd tree/a.r
check_sorted t_r 0 -t r -l needle tree
exp_paths tree/Gemfile tree/gem.rb
check_sorted t_rb 0 -t rb -l needle tree
exp_paths tree/README
check_sorted t_readme 0 -t readme -l needle tree
exp_paths tree/a.r tree/a.red
check_sorted t_red 0 -t red -l needle tree
exp_paths tree/a.rst
check_sorted t_rst 0 -t rst -l needle tree
exp_paths tree/a.sass tree/a.scss
check_sorted t_sass 0 -t sass -l needle tree
exp_paths tree/a.sbt tree/a.scala
check_sorted t_scala 0 -t scala -l needle tree
exp_paths tree/a.bash tree/a.sh tree/a.zsh
check_sorted t_sh 0 -t sh -l needle tree
exp_paths tree/a.sol
check_sorted t_solidity 0 -t solidity -l needle tree
exp_paths tree/a.psql tree/a.sql
check_sorted t_sql 0 -t sql -l needle tree
exp_paths tree/a.sv tree/a.v tree/x.h
check_sorted t_sv 0 -t sv -l needle tree
exp_paths tree/a.svg
check_sorted t_svg 0 -t svg -l needle tree
exp_paths tree/a.swift
check_sorted t_swift 0 -t swift -l needle tree
exp_paths tree/a.conf tree/a.service tree/a.timer
check_sorted t_systemd 0 -t systemd -l needle tree
exp_paths tree/a.bib tree/a.tex
check_sorted t_tex 0 -t tex -l needle tree
exp_paths tree/a.auto.tfvars tree/a.tf tree/terraform.tfvars
check_sorted t_tf 0 -t tf -l needle tree
exp_paths tree/a.cts tree/a.mts tree/a.ts tree/a.tsx
check_sorted t_ts 0 -t ts -l needle tree
exp_paths tree/a.cts tree/a.mts tree/a.ts tree/a.tsx
check_sorted t_typescript 0 -t typescript -l needle tree
exp_paths tree/a.ts
check_sorted t_typoscript 0 -t typoscript -l needle tree
exp_paths tree/a.v tree/a.vsh
check_sorted t_v 0 -t v -l needle tree
exp_paths tree/a.sv tree/a.v
check_sorted t_verilog 0 -t verilog -l needle tree
exp_paths tree/a.vim
check_sorted t_vim 0 -t vim -l needle tree
exp_paths tree/a.vim
check_sorted t_vimscript 0 -t vimscript -l needle tree
exp_paths tree/a.vue
check_sorted t_vue 0 -t vue -l needle tree
exp_paths tree/a.xml tree/a.xsd
check_sorted t_xml 0 -t xml -l needle tree
exp_paths tree/a.yaml tree/a.yml tree/docker-compose.dev.yml tree/docker-compose.yml
check_sorted t_yaml 0 -t yaml -l needle tree
exp_paths tree/a.Z
check_sorted t_z 0 -t z -l needle tree
exp_paths tree/a.zig
check_sorted t_zig 0 -t zig -l needle tree
exp_paths tree/a.zsh
check_sorted t_zsh 0 -t zsh -l needle tree
exp_paths tree/a.zst tree/a.zstd
check_sorted t_zstd 0 -t zstd -l needle tree
exp_all_except tree/a.adb tree/a.ads
check_sorted T_ada 0 -T ada -l needle tree
exp_paths hid/.gitignore hid/.ignore
check_sorted t_gitignore_hidden 0 --hidden -t gitignore -l needle hid

# --- bypass: explicit file and stdin are never type-filtered ----------
printf 'tree/c.py:needle x\n' >"$tmp/exp"
check_sorted t_explicit_file_bypass 0 -t rust needle tree/c.py
printf 'tree/a.rs:needle x\ntree/a.rs:needle y\n' >"$tmp/exp"
check_sorted T_explicit_file_bypass 0 -T rust needle tree/a.rs
printf -- '-:needle stdin\n' >"$tmp/exp"
printf 'needle stdin\n' | "$PRG" -t rust needle - \
    >"$tmp/out" 2>"$tmp/err"
_code=$?
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
    && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_types/t_stdin_bypass"
    pass=$((pass + 1))
else
    report_fail t_stdin_bypass 0 "$_code"
fi

# --- -T core and ordered last-match-wins ------------------------------
exp_all_except tree/a.rs tree/sub/b.rs
check_sorted T_rust 0 -T rust -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs tree/c.py tree/d.pyi
check_sorted T_union_rust_py 0 -T rust -T py -l needle tree
exp_all_except tree/c.py tree/d.pyi
check_sorted T_long_eq 0 --type-not=py -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs
check_sorted T_attached 0 -Trust -l needle tree
exp_all_except tree/c.py tree/d.pyi
check_sorted T_files_mode 0 --files -T py tree
: >"$tmp/exp"
check_sorted order_t_then_T_same 1 -t rust -T rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted order_T_then_t_same 0 -T rust -t rust -l needle tree
# x.h matches both c and cpp; the later selection decides.
exp_paths tree/x.c
check_sorted overlap_c_T_cpp 0 -t c -T cpp -l needle tree
exp_paths tree/x.c tree/x.h
check_sorted overlap_T_cpp_t_c 0 -T cpp -t c -l needle tree
# Unmatched files stay out once any -t is present.
exp_paths tree/a.rs tree/sub/b.rs
check_sorted t_rust_T_py 0 -t rust -T py -l needle tree

# --- all: recognised / unrecognised -----------------------------------
exp_all_except tree/noext tree/unknown.zzz tree/upper.RS
check_sorted t_all 0 -t all -l needle tree
exp_paths tree/noext tree/unknown.zzz tree/upper.RS
check_sorted T_all 0 -T all -l needle tree
exp_all_except tree/a.rs tree/sub/b.rs tree/noext \
    tree/unknown.zzz tree/upper.RS
check_sorted t_all_T_rust 0 -t all -T rust -l needle tree
exp_paths tree/a.rs tree/sub/b.rs
check_sorted T_all_t_rust 0 -T all -t rust -l needle tree

# --- errors: exit 2, empty stdout, stderr names the type --------------
check_error err_t_unknown bogus_xyz -t bogus_xyz needle tree
check_error err_T_unknown bogus_xyz -T bogus_xyz needle tree
check_error err_t_case_RUST RUST -t RUST needle tree
check_error err_t_comma 'rust,py' -t 'rust,py' needle tree
check_error err_t_empty '' -t '' needle tree
check_error err_type_eq_empty '' --type= needle tree
check_error err_t_missing '' -t
check_error err_type_not_missing '' --type-not
check_error err_tn_cluster_type_n '' -tn needle tree
check_error err_one_bad_poisons bogus_xyz \
    -t rust -t bogus_xyz needle tree

# --- --type-list --------------------------------------------------------
"$PRG" --type-list >"$tmp/list.out" 2>"$tmp/list.err" </dev/null
_list_code=$?
_list_lines=$(wc -l <"$tmp/list.out" | tr -d '[:space:]')
cut -d: -f1 "$tmp/list.out" >"$tmp/list.names"
LC_ALL=C sort "$tmp/list.names" >"$tmp/list.names.sorted"
LC_ALL=C sort -u "$tmp/list.names" >"$tmp/list.names.uniq"
printf 'sorted unique name: globs lines, exactly 208 types, no all\n' >"$tmp/exp"
cp "$tmp/list.out" "$tmp/out"
cp "$tmp/list.err" "$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
[ ! -s "$tmp/list.err" ] || _ok=0
[ "$_list_lines" -eq 208 ] || _ok=0
cmp -s "$tmp/list.names" "$tmp/list.names.sorted" || _ok=0
cmp -s "$tmp/list.names" "$tmp/list.names.uniq" || _ok=0
grep -q '^all:' "$tmp/list.out" && _ok=0
# Every line is "name: glob[, glob...]" with a non-empty glob list.
grep -v -E '^[A-Za-z0-9][A-Za-z0-9_-]*: [^ ].*' "$tmp/list.out" \
    >"$tmp/list.bad" || true
[ ! -s "$tmp/list.bad" ] || _ok=0
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_wellformed_sorted_unique_count"
    pass=$((pass + 1))
else
    report_fail list_wellformed_sorted_unique_count 0 "$_list_code"
fi

# Shared lines match upstream exactly; alias/extension lines
# match the shipped-registry contract (docs/step3/types.md s6).
printf '%s\n' \
    'rust: *.rs' \
    'py: *.py, *.pyi' \
    'python: *.py, *.pyi' \
    'pirbaba: *.prr' \
    'ruby: *.gemspec, *.rb, *.rbw, .irbrc, Gemfile, Rakefile, config.ru' \
    'ada: *.adb, *.ads' \
    'bazel: *.BUILD, *.bazel, *.bazelrc, *.bzl, BUILD, MODULE.bazel, WORKSPACE, WORKSPACE.bazel' \
    'elixir: *.eex, *.ex, *.exs, *.heex, *.leex, *.livemd' \
    'gitignore: .gitignore, .ignore' \
    'jsonl: *.jsonl' \
    'man: *.[0-9][cEFMmpSx], *.[0-9lnpx]' \
    'proto: *.proto' \
    'protobuf: *.proto' \
    'rb: *.gemspec, *.rb, *.rbw, .irbrc, Gemfile, Rakefile, config.ru' \
    'tf: *.auto.tfvars, *.auto.tfvars.json, *.terraform.lock.hcl, *.terraformrc, *.tf, *.tf.json, *.tfrc, terraform.rc, terraform.tfvars, terraform.tfvars.json' \
    'vue: *.vue' \
    'zsh: *.zsh, .zlogin, .zlogout, .zprofile, .zshenv, .zshrc, zlogin, zlogout, zprofile, zshenv, zshrc' \
    >"$tmp/exp"
cp "$tmp/list.out" "$tmp/out"
cp "$tmp/list.err" "$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
while IFS= read -r _line; do
    grep -x -F -q -- "$_line" "$tmp/list.out" || _ok=0
done <"$tmp/exp"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_exact_shared_lines"
    pass=$((pass + 1))
else
    report_fail list_exact_shared_lines 0 "$_list_code"
fi

# Every listed name must be selectable: -t <name> may match
# (0) or not (1) on this corpus, but never error (2).
printf 'every --type-list name selectable via -t\n' >"$tmp/exp"
: >"$tmp/out"
: >"$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
while IFS= read -r _name; do
    [ -n "$_name" ] || continue
    "$PRG" -t "$_name" -l needle tree >"$tmp/sel.out" 2>"$tmp/sel.err" \
        </dev/null
    _sel_code=$?
    if [ "$_sel_code" -eq 2 ] || [ -s "$tmp/sel.err" ]; then
        printf 'not selectable: %s (exit %s)\n' "$_name" "$_sel_code" \
            >>"$tmp/out"
        cat "$tmp/sel.err" >>"$tmp/err"
        _ok=0
    fi
done <"$tmp/list.names"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_every_name_selectable"
    pass=$((pass + 1))
else
    report_fail list_every_name_selectable 0 2
fi

# Every rg 14.1.0 type name is listed (203 names; the CI
# reference rg may be newer -- see docs/type-coverage.md).
cat >"$tmp/rg.names" <<'EOF'
ada
agda
aidl
alire
amake
asciidoc
asm
asp
ats
avro
awk
bat
batch
bazel
bitbake
brotli
buildstream
bzip2
c
cabal
candid
carp
cbor
ceylon
clojure
cmake
cmd
cml
coffeescript
config
coq
cpp
creole
crystal
cs
csharp
cshtml
csproj
css
csv
cuda
cython
d
dart
devicetree
dhall
diff
dita
docker
dockercompose
dts
dvc
ebuild
edn
elisp
elixir
elm
erb
erlang
fennel
fidl
fish
flatbuffers
fortran
fsharp
fut
gap
gn
go
gprbuild
gradle
graphql
groovy
gzip
h
haml
hare
haskell
hbs
hs
html
hy
idris
janet
java
jinja
jl
js
json
jsonl
julia
jupyter
k
kotlin
lean
less
license
lilypond
lisp
lock
log
lua
lz4
lzma
m4
make
mako
man
markdown
matlab
md
meson
minified
mint
mk
ml
motoko
msbuild
nim
nix
objc
objcpp
ocaml
org
pants
pascal
pdf
perl
php
po
pod
postscript
prolog
protobuf
ps
puppet
purs
py
python
qmake
qml
r
racket
raku
rdoc
readme
reasonml
red
rescript
robot
rst
ruby
rust
sass
scala
sh
slim
smarty
sml
solidity
soy
spark
spec
sql
stylus
sv
svg
swift
swig
systemd
taskpaper
tcl
tex
texinfo
textile
tf
thrift
toml
ts
twig
txt
typescript
typoscript
usd
v
vala
vb
vcl
verilog
vhdl
vim
vimscript
webidl
wiki
xml
xz
yacc
yaml
yang
z
zig
zsh
zstd
EOF
printf 'all 203 rg 14.1.0 type names listed\n' >"$tmp/exp"
: >"$tmp/out"
: >"$tmp/err"
_ok=1
[ "$_list_code" -eq 0 ] || _ok=0
while IFS= read -r _name; do
    grep -q "^$_name:" "$tmp/list.out" || {
        printf 'missing from --type-list: %s\n' "$_name" >>"$tmp/out"
        _ok=0
    }
done <"$tmp/rg.names"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/list_all_rg14_names_present"
    pass=$((pass + 1))
else
    report_fail list_all_rg14_names_present 0 "$_list_code"
fi

# Full-table matcher proof: for every listed type except
# gitignore (dotfiles, probed above), -t <type> over the
# corpus yields exactly the pinned path set. Data lines are
# "type path..."; paths are corpus-relative, sorted compare.
cat >"$tmp/registry.expected" <<'EOF'
ada tree/a.adb tree/a.ads
agda tree/a.agda tree/a.lagda
aidl tree/a.aidl
alire tree/alire.toml
amake tree/a.bp
asciidoc tree/a.adoc tree/a.asciidoc
asm tree/a.S tree/a.asm tree/a.s
asp tree/a.ascx tree/a.aspx
ats tree/a.ats tree/a.dats
avro tree/a.avdl tree/a.avsc
awk tree/a.awk
bat tree/a.bat
batch tree/a.bat
bazel tree/BUILD tree/WORKSPACE tree/a.bzl
bitbake tree/a.bb tree/a.bbappend tree/a.conf tree/a.inc
brotli tree/a.br
buildstream tree/a.bst
bzip2 tree/a.bz2 tree/a.tbz2
c tree/x.c tree/x.h
cabal tree/a.cabal
candid tree/a.did
carp tree/a.carp
cbor tree/a.cbor
ceylon tree/a.ceylon
clojure tree/a.clj tree/a.cljs
cmake tree/CMakeLists.txt tree/build.cmake
cmd tree/a.bat tree/a.cmd
cml tree/a.cml
coffeescript tree/a.coffee
config tree/a.cfg tree/a.conf tree/a.ini
coq tree/a.v
cpp tree/x.cpp tree/x.h tree/x.hpp
creole tree/a.creole
crystal tree/Projectfile tree/a.cr
cs tree/a.cs
csharp tree/a.cs
cshtml tree/a.cshtml
csproj tree/a.csproj
css tree/a.css tree/a.scss
csv tree/a.csv
cuda tree/a.cu tree/a.cuh
cython tree/a.pxd
d tree/a.d
dart tree/a.dart
devicetree tree/a.dts
dhall tree/a.dhall
diff tree/a.diff tree/a.patch
dita tree/a.dita
docker tree/Dockerfile tree/dev.Dockerfile
dockercompose tree/docker-compose.dev.yml tree/docker-compose.yml
dts tree/a.dts
dvc tree/a.dvc
ebuild tree/a.ebuild tree/a.eclass
edn tree/a.edn
elisp tree/a.el
elixir tree/a.eex tree/a.ex tree/a.livemd
elm tree/a.elm
erb tree/a.erb
erlang tree/a.erl tree/a.hrl
fennel tree/a.fnl
fidl tree/a.fidl
fish tree/a.fish
flatbuffers tree/a.fbs
fortran tree/a.F tree/a.f tree/a.f90
fsharp tree/a.fs tree/a.fsx
fut tree/a.fut
gap tree/a.gap tree/a.gd
gn tree/a.gn tree/a.gni
go tree/a.go
gprbuild tree/a.gpr
gradle tree/a.gradle tree/gradlew
graphql tree/a.graphql tree/a.graphqls
groovy tree/a.gradle tree/a.groovy
gzip tree/a.gz tree/a.tgz
h tree/x.h tree/x.hpp
haml tree/a.haml
hare tree/a.ha
haskell tree/a.hs tree/a.lhs
hbs tree/a.hbs
hs tree/a.hs tree/a.lhs
html tree/a.ejs tree/a.htm tree/a.html
hy tree/a.hy
idris tree/a.idr tree/a.lidr
janet tree/a.janet
java tree/a.java tree/a.properties
jinja tree/a.j2 tree/a.jinja
jl tree/a.jl
js tree/a.cjs tree/a.js tree/a.jsx tree/a.min.js tree/a.mjs tree/a.vue
json tree/composer.lock tree/g.json
jsonl tree/data.jsonl
julia tree/a.jl
jupyter tree/a.ipynb
k tree/a.k
kotlin tree/a.kt tree/a.kts
lean tree/a.lean
less tree/a.less
license tree/COPYING tree/LICENSE
lilypond tree/a.ily tree/a.ly
lisp tree/a.el tree/a.jl tree/a.lisp tree/a.sc
lock tree/Cargo.lock tree/composer.lock
log tree/a.log
lua tree/a.lua
lz4 tree/a.lz4
lzma tree/a.lzma
m4 tree/a.ac tree/a.m4
make tree/Makefile tree/makefile
mako tree/a.mako tree/a.mao
man tree/a.1 tree/a.1m
markdown tree/a.markdown tree/a.mdx tree/f.md
matlab tree/a.m
md tree/a.markdown tree/a.mdx tree/f.md
meson tree/meson.build tree/meson.options
minified tree/a.min.js
mint tree/a.mint
mk tree/mkfile
ml tree/a.ml
motoko tree/a.mo
msbuild tree/a.csproj tree/a.sln
nim tree/a.nim tree/a.nimble
nix tree/a.nix
objc tree/a.m tree/x.h
objcpp tree/a.mm tree/x.h
ocaml tree/a.ml tree/a.mli
org tree/a.org tree/a.org_archive
pants tree/BUILD
pascal tree/a.inc tree/a.pas tree/a.pp
pdf tree/a.pdf
perl tree/a.pl tree/a.pm tree/a.t
php tree/a.php tree/a.phtml
pirbaba tree/code.prr
po tree/a.po
pod tree/a.pod
postscript tree/a.eps
prolog tree/a.pl tree/a.pro
proto tree/a.proto
protobuf tree/a.proto
ps tree/a.ps1
puppet tree/a.erb tree/a.pp tree/gem.rb
purs tree/a.purs
py tree/c.py tree/d.pyi
python tree/c.py tree/d.pyi
qmake tree/a.pri tree/a.pro
qml tree/a.qml
r tree/a.R tree/a.Rmd tree/a.r
racket tree/a.rkt
raku tree/a.raku tree/a.rakumod
rb tree/Gemfile tree/gem.rb
rdoc tree/a.rdoc
readme tree/README
reasonml tree/a.re
red tree/a.r tree/a.red
rescript tree/a.res
robot tree/a.robot
rst tree/a.rst
ruby tree/Gemfile tree/gem.rb
rust tree/a.rs tree/sub/b.rs
sass tree/a.sass tree/a.scss
scala tree/a.sbt tree/a.scala
sh tree/a.bash tree/a.sh tree/a.zsh
slim tree/a.slim
smarty tree/a.tpl
sml tree/a.sig tree/a.sml
solidity tree/a.sol
soy tree/a.soy
spark tree/a.spark
spec tree/a.spec
sql tree/a.psql tree/a.sql
stylus tree/a.styl
sv tree/a.sv tree/a.v tree/x.h
svg tree/a.svg
swift tree/a.swift
swig tree/a.def tree/a.i
systemd tree/a.conf tree/a.service tree/a.timer
taskpaper tree/a.taskpaper
tcl tree/a.tcl
tex tree/a.bib tree/a.tex
texinfo tree/a.texi
textile tree/a.textile
tf tree/a.auto.tfvars tree/a.tf tree/terraform.tfvars
thrift tree/a.thrift
toml tree/Cargo.lock tree/alire.toml tree/conf.toml
ts tree/a.cts tree/a.mts tree/a.ts tree/a.tsx
twig tree/a.twig
txt tree/CMakeLists.txt tree/dir.rs/inner.txt tree/e.txt
typescript tree/a.cts tree/a.mts tree/a.ts tree/a.tsx
typoscript tree/a.ts
usd tree/a.usd tree/a.usda
v tree/a.v tree/a.vsh
vala tree/a.vala
vb tree/a.vb
vcl tree/a.vcl
verilog tree/a.sv tree/a.v
vhdl tree/a.vhd
vim tree/a.vim
vimscript tree/a.vim
vue tree/a.vue
webidl tree/a.idl
wiki tree/a.wiki
xml tree/a.xml tree/a.xsd
xz tree/a.txz tree/a.xz
yacc tree/a.y
yaml tree/a.yaml tree/a.yml tree/docker-compose.dev.yml tree/docker-compose.yml
yang tree/a.yang
z tree/a.Z
zig tree/a.zig
zsh tree/a.zsh
zstd tree/a.zst tree/a.zstd
EOF
printf 'every type matcher matches its pinned corpus set\n' >"$tmp/exp"
: >"$tmp/out"
: >"$tmp/err"
_ok=1
while IFS= read -r _line; do
    _type=${_line%% *}
    printf '%s\n' "${_line#* }" | tr ' ' '\n' >"$tmp/reg.exp"
    "$PRG" -t "$_type" -l needle tree >"$tmp/reg.out" 2>"$tmp/reg.err" </dev/null
    _reg_code=$?
    LC_ALL=C sort "$tmp/reg.exp" >"$tmp/reg.exp.sorted"
    LC_ALL=C sort "$tmp/reg.out" >"$tmp/reg.out.sorted"
    if [ "$_reg_code" -ne 0 ] || [ -s "$tmp/reg.err" ] \
        || ! cmp -s "$tmp/reg.exp.sorted" "$tmp/reg.out.sorted"; then
        printf 'type %s: exit %s, want:\n' "$_type" "$_reg_code" >>"$tmp/out"
        cat "$tmp/reg.exp.sorted" >>"$tmp/out"
        printf 'got:\n' >>"$tmp/out"
        cat "$tmp/reg.out.sorted" >>"$tmp/out"
        cat "$tmp/reg.err" >>"$tmp/err"
        _ok=0
    fi
done <"$tmp/registry.expected"
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_types/registry_depth_all_types"
    pass=$((pass + 1))
else
    report_fail registry_depth_all_types 0 1
fi

# A pattern/path argument is ignored, byte for byte.
cp "$tmp/list.out" "$tmp/exp"
check_sorted list_pattern_ignored 0 --type-list needle tree
check_error err_list_unknown_t bogus_xyz -t bogus_xyz --type-list
check_error err_list_bad_flag_after '' --type-list --bogus-xyz
check_error err_list_eq_value '' --type-list=foo

total=$((pass + fail))
echo "VERIFY TYPES $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
