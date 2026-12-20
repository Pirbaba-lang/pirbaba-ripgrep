# Bash completion for prg (pirbaba-ripgrep).
#
# Install (user):  source /path/to/prg.bash
# Install (system): copy to /etc/bash_completion.d/prg
#                   or ~/.local/share/bash-completion/completions/prg
#
# Standalone: does not require the bash-completion package.

_prg() {
    local cur prev words cword
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev=""
    if (( COMP_CWORD > 0 )); then
        prev="${COMP_WORDS[COMP_CWORD-1]}"
    fi
    words=("${COMP_WORDS[@]}")
    cword=$COMP_CWORD
    COMPREPLY=()

    # Long options that take no argument.
    local opts_noarg="
        --help --version --selftest
        --hidden --no-hidden
        --ignore-case --smart-case --case-sensitive
        --invert-match --word-regexp --line-regexp --only-matching
        --count --count-matches
        --files-with-matches --files-without-match
        --line-number --no-line-number
        --with-filename --no-filename
        --heading --no-heading
        --json --files --type-list
        --no-ignore-global --no-ignore-parent --no-ignore-vcs
        --trim --no-trim
    "

    # Long options that take an argument (offered with a trailing "=").
    local opts_arg="
        --engine= --generate= --hyperlink-format=
        --regexp= --file= --glob= --iglob=
        --type= --type-not= --type-add= --type-clear=
        --replace= --color= --colors=
        --sort= --sortr=
        --max-count= --max-columns= --max-filesize= --max-depth=
        --threads= --context= --after-context= --before-context=
        --encoding= --pre= --pre-glob= --ignore-file=
    "

    local types="
        ada agda aidl alire amake asciidoc asm asp aspnet ats avro awk
        bazel bitbake brotli buildstream bzl c cabal ceylon cmake
        coffeescript config cpp creole crystal cs css csv cuda cue
        d dart dhall diff docker dockercompose dvc edn elixir elm
        erlang fennel fidl fish fortran fsharp gap gawk glsl gn go
        gomod gradle graphql groovy gzip h haskell hbs hs html idr
        java jl js json jsonl julia jupyter kotlin less license lisp
        lock log lua m4 make man markdown md meson mint mk msbuild
        nim nix objc objcpp ocaml org pascal pdf perl php plist
        postscript powershell proto ps py pyi qmake r racket ragel
        readme reason rescript robot rst ruby rust sass scala scss
        sh sml solidity sql sty svg swift swig systemd taskpaper
        tex textile tf thrift toml ts twig txt typoscript v vala vb
        verilog vhdl vim vue wat webidl wiki xml xz yaml yang zig zsh
    "

    # Value completion for "--opt=value" form.
    if [[ $cur == --*=* ]]; then
        local opt="${cur%%=*}" val="${cur#*=}" vals=""
        case $opt in
            --engine)           vals="default pcre2 auto" ;;
            --generate)         vals="man complete-bash complete-zsh complete-fish complete-powershell bash zsh fish powershell" ;;
            --hyperlink-format) vals="none default" ;;
            --color)            vals="never auto always ansi" ;;
            --sort|--sortr)     vals="none path modified accessed created" ;;
            --type|--type-not|--type-clear) vals="$types" ;;
            --encoding)         vals="auto none utf-8 utf-16le utf-16be ascii" ;;
                COMPREPLY=( $(compgen -f -- "$val") )
                return 0 ;;
            *)                  return 0 ;;
        esac
        COMPREPLY=( $(compgen -W "$vals" -- "$val") )
        # Re-attach the "--opt=" prefix to each candidate.
        local i
        for i in "${!COMPREPLY[@]}"; do
            COMPREPLY[i]="${opt}=${COMPREPLY[i]}"
        done
        # Values are complete; do not append a space after "=" forms.
        compopt -o nospace 2>/dev/null
        return 0
    fi

    # Value completion when the previous word is an option taking a value.
    case $prev in
        --engine)
            COMPREPLY=( $(compgen -W "default pcre2 auto" -- "$cur") ); return 0 ;;
        --generate)
            COMPREPLY=( $(compgen -W "man complete-bash complete-zsh complete-fish complete-powershell bash zsh fish powershell" -- "$cur") ); return 0 ;;
        --hyperlink-format)
            COMPREPLY=( $(compgen -W "none default" -- "$cur") ); return 0 ;;
        --color)
            COMPREPLY=( $(compgen -W "never auto always ansi" -- "$cur") ); return 0 ;;
        --sort|--sortr)
            COMPREPLY=( $(compgen -W "none path modified accessed created" -- "$cur") ); return 0 ;;
        --type|--type-not|--type-clear|-t|-T)
            COMPREPLY=( $(compgen -W "$types" -- "$cur") ); return 0 ;;
        --encoding)
            COMPREPLY=( $(compgen -W "auto none utf-8 utf-16le utf-16be ascii" -- "$cur") ); return 0 ;;
            COMPREPLY=( $(compgen -f -- "$cur") ); return 0 ;;
        --regexp|--glob|--iglob|--type-add|--replace|--colors|\
        --max-count|--max-columns|--max-filesize|--max-depth|\
        --threads|--context|--after-context|--before-context|\
        -e|-g|-r|-A|-B|-C|-m|-j|-M)
            # Free-form pattern / number / spec: no completion.
            return 0 ;;
    esac

    # After "--", everything is a path.
    local i
    for (( i = 1; i < cword; i++ )); do
        if [[ ${words[i]} == -- ]]; then
            COMPREPLY=( $(compgen -f -- "$cur") )
            return 0
        fi
    done

    if [[ $cur == --* ]]; then
        COMPREPLY=( $(compgen -W "$opts_noarg $opts_arg" -- "$cur") )
        # Keep the cursor attached after "--opt=" so the value can follow.
        if [[ ${#COMPREPLY[@]} -eq 1 && ${COMPREPLY[0]} == *= ]]; then
            compopt -o nospace 2>/dev/null
        fi
        return 0
    fi

    if [[ $cur == -* && $cur != - ]]; then
        # Short flags; combinable booleans plus value-taking letters.
        local shorts="-h -V -n -N -i -S -s -F -v -w -x -o -c -l -L -H -I
                      -U -a -z -P -q -u -0 -e -f -g -t -T -r -A -B -C
                      -m -j -M -b -d"
        COMPREPLY=( $(compgen -W "$shorts" -- "$cur") )
        return 0
    fi

    # Positional argument: pattern first, then paths. Offer file names,
    # which is right for paths and harmless for the pattern.
    COMPREPLY=( $(compgen -f -- "$cur") )
    return 0
}

complete -F _prg prg
complete -F _prg pirbaba-ripgrep
