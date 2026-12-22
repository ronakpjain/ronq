# shellcheck shell=bash
# Bash completion for ronq. Source this file from ~/.bashrc:
#   source /path/to/ronq/completions/ronq.bash

_ronq_dequote() {
    local input=$1
    local output=''
    local char
    local i

    for ((i = 0; i < ${#input}; i++)); do
        char=${input:i:1}
        if [[ $char == '\' ]]; then
            i=$((i + 1))
            output+="${input:i:1}"
        elif [[ $char == '"' || $char == "'" ]]; then
            :
        else
            output+=$char
        fi
    done
    printf '%s' "$output"
}

_ronq_complete() {
    local raw cur word option line
    local i
    local expecting_value=0
    local ended_options=0
    local seen_positional=0
    local -a matches=()
    local -a options=(--help --list --dry-run --strict --check --init --split --jobs --)

    COMPREPLY=()
    raw=${COMP_WORDS[COMP_CWORD]:-}

    i=1
    while ((i < COMP_CWORD)); do
        word=${COMP_WORDS[i]}
        if ((ended_options)); then
            seen_positional=1
        elif ((expecting_value)); then
            expecting_value=0
        elif [[ $word == -- ]]; then
            ended_options=1
        elif [[ $word == --jobs ]]; then
            expecting_value=1
        elif [[ $word == -* ]]; then
            :
        else
            seen_positional=1
        fi
        i=$((i + 1))
    done

    if ((expecting_value)); then
        return 0
    fi

    cur=$(_ronq_dequote "$raw")

    if ((!ended_options)) && [[ $cur == -* ]]; then
        for option in "${options[@]}"; do
            case $option in
                "$cur"*) matches+=("$option") ;;
            esac
        done
    elif ((!seen_positional)); then
        while IFS= read -r line || [[ -n $line ]]; do
            [[ -n $line ]] || continue
            case $line in
                "$cur"*) matches+=("$line") ;;
            esac
        done < <(ronq --list 2>/dev/null)
    fi

    if (( ${#matches[@]} > 0 )); then
        COMPREPLY=("${matches[@]}")
    fi
}

complete -o filenames -F _ronq_complete ronq
