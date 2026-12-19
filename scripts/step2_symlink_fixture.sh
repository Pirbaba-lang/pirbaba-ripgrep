#!/bin/sh
# step2_symlink_fixture.sh -- generate the Step 2 symlink test fixture.
#
# Usage:
#   scripts/step2_symlink_fixture.sh [DEST_DIR]
#   scripts/step2_symlink_fixture.sh --help
#
# Creates a deterministic directory tree full of symlinks for testing
# how pirbaba-ripgrep walks links, with and without --follow/-L, and
# when a link is named explicitly on the command line. The fixture is
# GENERATED, never committed: it contains absolute symlinks that are
# only valid on the machine that created them, so CI (or a test case)
# regenerates it into a scratch directory on every run.
#
# If DEST_DIR is omitted, a fresh directory is made with mktemp under
# ${TMPDIR:-/tmp}. Either way the script prints a key=value manifest
# on stdout (and nothing else on stdout), starting with the canonical
# fixture_root / search_tree paths; tests should use those printed
# paths rather than assuming DEST_DIR came back unchanged (a relative
# DEST_DIR, or one reached through a symlinked parent such as /tmp on
# macOS, resolves to a different absolute spelling).
#
# Safety / idempotency:
#   * Re-running against a fixture this script created (recognised by
#     the .step2-symlink-fixture marker file at the fixture root)
#     deletes and recreates it, so runs are repeatable.
#   * A non-empty DEST_DIR without that marker is refused, untouched:
#     this script never rm -rf's a directory it did not create.
#   * DEST_DIR itself being a symlink, a non-directory, or a system
#     path (/, /tmp, $HOME, ...) is refused.
#   * Deleting a previous fixture is safe around the loop links:
#     rm does not follow symlinks, it unlinks them.
#   * On a filesystem without symlink support the script fails loudly
#     (exit 1) instead of silently producing a link-less tree that
#     would make symlink tests pass vacuously.
#
# Exit codes: 0 = fixture created and self-checked; 1 = creation or
# self-check failed; 2 = usage error or refused destination.
#
# Layout (search_tree is the directory a recursive search should be
# pointed at; outside/ sits next to it, reachable from tree/ only by
# following a link). Every real file contains the word "needle" plus
# a unique marker word, so duplicate hits arriving via different link
# paths are distinguishable. The marker file contains no "needle".
#
#   DEST_DIR/
#     .step2-symlink-fixture      marker (regular file, no needle)
#     tree/                       <- recursive search root
#       plain.txt                 needle plain (two needle lines)
#       realdir/
#         inner.txt               needle inner
#         deep/deeper.txt         needle deeper
#         .hidden_inner.txt       needle hidden-inner
#         up_link -> ..           dir link to tree/ (ancestor loop)
#         self_dir_link -> .      dir link to realdir/ itself
#       dir with space/
#         space file.txt          needle space
#       empty_dir/                real empty directory
#       .hidden_real.txt          needle hidden-real
#       .hidden_link.txt -> plain.txt        hidden link, real target
#       file_link.txt -> plain.txt           relative file link
#       abs_file_link.txt -> DEST_DIR/tree/plain.txt
#       dir_link -> realdir                  relative dir link
#       abs_dir_link -> DEST_DIR/tree/realdir
#       outside_file_link.txt -> ../outside/outside.txt
#       outside_dir_link -> ../outside
#       chain_link_1.txt -> chain_link_2.txt
#       chain_link_2.txt -> chain_link_3.txt
#       chain_link_3.txt -> plain.txt        3-hop chain to a file
#       link_to_hidden.txt -> .hidden_real.txt
#                                 visible link, hidden target
#       link with space.txt -> dir with space/space file.txt
#       empty_dir_link -> empty_dir
#       broken_file_link.txt -> missing_target.txt   dangling
#       broken_dir_link -> missing_dir               dangling
#       broken_chain_link.txt -> broken_file_link.txt
#       self_ref_link.txt -> self_ref_link.txt       ELOOP
#       mutual_link_a.txt -> mutual_link_b.txt       ELOOP pair
#       mutual_link_b.txt -> mutual_link_a.txt
#       loop_link -> .              dir link to tree/ itself
#       parent_loop_link -> ..      dir link to the fixture root
#     outside/
#       outside.txt               needle outside
#       nested/outside_nested.txt needle outside-nested
#       .hidden_outside.txt       needle hidden-outside
#       back_link -> ../tree      link back into the search tree
#
# Probes this fixture exists for (intended ripgrep semantics; the
# tests, not this generator, assert them):
#   * Recursive search of tree/ without --follow: only real,
#     non-hidden files match (plain, inner, deeper, space = 5 needle
#     lines in 4 files). No link is traversed or searched, and the
#     broken/loop links produce no error and no hang.
#   * Recursive search with --follow: file, dir, absolute, chain,
#     outside and space links are searched (same content again under
#     each link path); link_to_hidden is searched while .hidden_link
#     and the hidden real files stay skipped (hiddenness is judged by
#     the name walked, not the target); broken/self-ref/mutual links
#     and the ancestor loops (loop_link, parent_loop_link, up_link,
#     self_dir_link, outside/back_link) must surface as errors or be
#     pruned by loop detection -- never an infinite walk. Tests that
#     follow links should run under a timeout.
#   * Explicit path arguments: file_link.txt / dir_link named
#     directly are searched even without --follow; an explicitly
#     named broken link is an error (exit 2 territory), not silence.

set -eu

marker_name=.step2-symlink-fixture

usage() {
    cat <<'EOF'
usage: step2_symlink_fixture.sh [DEST_DIR]

Generate the Step 2 symlink fixture (see the header of this script
for the layout) in DEST_DIR, or in a fresh mktemp directory if
DEST_DIR is omitted. Prints a key=value manifest on stdout; use the
printed fixture_root/search_tree paths. Re-running on a fixture this
script created recreates it; a non-empty directory without its
marker file is refused untouched.
EOF
}

# die: usage error / refused destination. fail: creation went wrong.
die() {
    printf '%s\n' "step2_symlink_fixture: $*" >&2
    exit 2
}

fail() {
    printf '%s\n' "step2_symlink_fixture: $*" >&2
    exit 1
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 2
fi
case ${1:-} in
    -h | --help)
        usage
        exit 0
        ;;
esac

fresh=0
if [ "$#" -eq 1 ]; then
    dest=$1
else
    dest=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step2-symlink.XXXXXX") ||
        fail "mktemp failed under ${TMPDIR:-/tmp}"
    fresh=1
fi

# Normalise trailing slashes so the guards below see "/tmp", not
# "/tmp/". (A lone "/" is left alone and refused by the guard.)
while [ "$dest" != "/" ]; do
    case $dest in
        */) dest=${dest%/} ;;
        *) break ;;
    esac
done

case $dest in
    '' | / | . | .. | /tmp | /home | /root | /usr | /etc | /var | /bin | /sbin | /lib | /opt)
        die "refusing unsafe destination: '$dest'"
        ;;
    *'
'*)
        # A newline in the path would corrupt the key=value manifest.
        die "destination must not contain a newline"
        ;;
esac
if [ -n "${HOME:-}" ] && [ "$dest" = "$HOME" ]; then
    die "refusing unsafe destination: '$dest' (home directory)"
fi

dir_is_empty() {
    # Unmatched globs stay literal in POSIX sh and fail -e/-L, which
    # is exactly the empty case. The three patterns cover plain,
    # dotfile and dot-dotfile names.
    for entry in "$1"/* "$1"/.[!.]* "$1"/..?*; do
        if [ -e "$entry" ] || [ -L "$entry" ]; then
            return 1
        fi
    done
    return 0
}

if [ "$fresh" -eq 0 ]; then
    if [ -L "$dest" ]; then
        die "destination is a symlink, refusing to follow it: $dest"
    fi
    if [ -e "$dest" ]; then
        if [ ! -d "$dest" ]; then
            die "destination exists and is not a directory: $dest"
        fi
        if [ -f "$dest/$marker_name" ] && [ ! -L "$dest/$marker_name" ]; then
            # Our own previous fixture: delete and recreate. rm does
            # not follow the loop/broken links inside; it unlinks
            # them, so this cannot chase loop_link forever.
            rm -rf -- "$dest" || fail "cannot remove previous fixture: $dest"
        elif ! dir_is_empty "$dest"; then
            die "destination is not empty and has no $marker_name marker, refusing to overwrite: $dest"
        fi
    fi
fi

mkdir -p -- "$dest" || fail "cannot create destination: $dest"

# Canonical absolute root: absolute symlinks and the printed manifest
# must name the fixture as it really sits on disk, whatever spelling
# (relative, symlinked parent) the caller used.
abs_root=$(CDPATH= cd -- "$dest" && pwd -P) ||
    fail "cannot resolve destination: $dest"
tree=$abs_root/tree
outside=$abs_root/outside

mkdir -p -- \
    "$tree/realdir/deep" \
    "$tree/dir with space" \
    "$tree/empty_dir" \
    "$outside/nested" ||
    fail "cannot create fixture directories under $abs_root"

# Marker first: if creation dies halfway, a re-run still recognises
# the half-built tree as ours and may delete it. No "needle" inside.
printf '%s\n' 'pirbaba-ripgrep step2 symlink fixture v1' \
    >"$abs_root/$marker_name" ||
    fail "cannot write marker file in $abs_root"

# --- real files ------------------------------------------------------
# Deterministic content, no timestamps. Each file's marker word is
# unique so hits via different link paths stay distinguishable.
printf '%s\n' 'needle plain one' 'plain filler' 'needle plain two' \
    >"$tree/plain.txt"
printf '%s\n' 'needle inner' >"$tree/realdir/inner.txt"
printf '%s\n' 'needle deeper' >"$tree/realdir/deep/deeper.txt"
printf '%s\n' 'needle hidden-inner' >"$tree/realdir/.hidden_inner.txt"
printf '%s\n' 'needle space' >"$tree/dir with space/space file.txt"
printf '%s\n' 'needle hidden-real' >"$tree/.hidden_real.txt"
printf '%s\n' 'needle outside' >"$outside/outside.txt"
printf '%s\n' 'needle outside-nested' >"$outside/nested/outside_nested.txt"
printf '%s\n' 'needle hidden-outside' >"$outside/.hidden_outside.txt"

# --- symlinks --------------------------------------------------------
make_link() {
    # make_link TARGET LINK_PATH -- TARGET is stored verbatim, so
    # relative targets stay relative to the link's own directory.
    ln -s "$1" "$2" ||
        fail "cannot create symlink $2 -> $1 (symlink-capable filesystem required)"
}

# File and directory links, relative and absolute.
make_link plain.txt "$tree/file_link.txt"
make_link "$tree/plain.txt" "$tree/abs_file_link.txt"
make_link realdir "$tree/dir_link"
make_link "$tree/realdir" "$tree/abs_dir_link"
make_link .hidden_real.txt "$tree/link_to_hidden.txt"
make_link plain.txt "$tree/.hidden_link.txt"
make_link 'dir with space/space file.txt' "$tree/link with space.txt"
make_link empty_dir "$tree/empty_dir_link"

# Links escaping the search tree, and one back into it.
make_link ../outside/outside.txt "$tree/outside_file_link.txt"
make_link ../outside "$tree/outside_dir_link"
make_link ../tree "$outside/back_link"

# Multi-hop chain ending at a real file.
make_link chain_link_2.txt "$tree/chain_link_1.txt"
make_link chain_link_3.txt "$tree/chain_link_2.txt"
make_link plain.txt "$tree/chain_link_3.txt"

# Dangling links: direct, directory-shaped, and via a chain.
make_link missing_target.txt "$tree/broken_file_link.txt"
make_link missing_dir "$tree/broken_dir_link"
make_link broken_file_link.txt "$tree/broken_chain_link.txt"

# Resolution loops (ELOOP): self-reference and a mutual pair.
make_link self_ref_link.txt "$tree/self_ref_link.txt"
make_link mutual_link_b.txt "$tree/mutual_link_a.txt"
make_link mutual_link_a.txt "$tree/mutual_link_b.txt"

# Directory loops: to the search root, its parent, an ancestor from
# inside a subdirectory, and a directory onto itself. A --follow
# walk must prune or report these, never recurse forever.
make_link . "$tree/loop_link"
make_link .. "$tree/parent_loop_link"
make_link .. "$tree/realdir/up_link"
make_link . "$tree/realdir/self_dir_link"

# --- self-check ------------------------------------------------------
# Verify the tree on disk really has the shape promised above, so a
# filesystem or ln quirk fails here instead of corrupting test
# expectations downstream. -f/-d follow links; -L does not.
expect_real_file() {
    if [ ! -f "$1" ] || [ -L "$1" ]; then
        fail "self-check: expected regular file: $1"
    fi
}
expect_link() {
    if [ ! -L "$1" ]; then
        fail "self-check: expected symlink: $1"
    fi
}
expect_file_link() {
    expect_link "$1"
    if [ ! -f "$1" ]; then
        fail "self-check: symlink does not resolve to a file: $1"
    fi
}
expect_dir_link() {
    expect_link "$1"
    if [ ! -d "$1" ]; then
        fail "self-check: symlink does not resolve to a directory: $1"
    fi
}
expect_dead_link() {
    # Broken and ELOOP links: present as links, resolve to nothing.
    expect_link "$1"
    if [ -e "$1" ]; then
        fail "self-check: symlink unexpectedly resolves: $1"
    fi
}

expect_real_file "$abs_root/$marker_name"
expect_real_file "$tree/plain.txt"
expect_real_file "$tree/realdir/inner.txt"
expect_real_file "$tree/realdir/deep/deeper.txt"
expect_real_file "$outside/outside.txt"

expect_file_link "$tree/file_link.txt"
expect_file_link "$tree/abs_file_link.txt"
expect_file_link "$tree/outside_file_link.txt"
expect_file_link "$tree/chain_link_1.txt"
expect_file_link "$tree/link_to_hidden.txt"
expect_file_link "$tree/.hidden_link.txt"
expect_file_link "$tree/link with space.txt"

expect_dir_link "$tree/dir_link"
expect_dir_link "$tree/abs_dir_link"
expect_dir_link "$tree/outside_dir_link"
expect_dir_link "$outside/back_link"
expect_dir_link "$tree/empty_dir_link"
expect_dir_link "$tree/loop_link"
expect_dir_link "$tree/parent_loop_link"
expect_dir_link "$tree/realdir/up_link"
expect_dir_link "$tree/realdir/self_dir_link"

expect_dead_link "$tree/broken_file_link.txt"
expect_dead_link "$tree/broken_dir_link"
expect_dead_link "$tree/broken_chain_link.txt"
expect_dead_link "$tree/self_ref_link.txt"
expect_dead_link "$tree/mutual_link_a.txt"
expect_dead_link "$tree/mutual_link_b.txt"

# --- manifest --------------------------------------------------------
# stdout carries only these key=value lines, so a test can capture
# and parse them (values may contain spaces; split on the first '=').
printf '%s=%s\n' \
    fixture_root "$abs_root" \
    search_tree "$tree" \
    outside_dir "$outside" \
    marker_file "$abs_root/$marker_name" \
    plain_file "$tree/plain.txt" \
    real_dir "$tree/realdir" \
    file_link "$tree/file_link.txt" \
    abs_file_link "$tree/abs_file_link.txt" \
    dir_link "$tree/dir_link" \
    abs_dir_link "$tree/abs_dir_link" \
    outside_file_link "$tree/outside_file_link.txt" \
    outside_dir_link "$tree/outside_dir_link" \
    chain_link "$tree/chain_link_1.txt" \
    hidden_link "$tree/.hidden_link.txt" \
    link_to_hidden "$tree/link_to_hidden.txt" \
    broken_file_link "$tree/broken_file_link.txt" \
    broken_dir_link "$tree/broken_dir_link" \
    self_ref_link "$tree/self_ref_link.txt" \
    loop_link "$tree/loop_link" \
    parent_loop_link "$tree/parent_loop_link"

exit 0
