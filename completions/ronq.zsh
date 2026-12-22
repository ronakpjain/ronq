#compdef ronq
# Zsh completion for ronq. Source this file from ~/.zshrc:
#   source /path/to/ronq/completions/ronq.zsh

_ronq() {
    local raw cur word option line
    local -i i expecting_value=0 ended_options=0 seen_positional=0
    local -a matches=()
    local -a options=(--help --list --dry-run --strict --check --init --split --jobs --)

    raw=${words[CURRENT]:-}

    i=2
    while (( i < CURRENT )); do
        word=${words[i]}
        if (( ended_options )); then
            seen_positional=1
        elif (( expecting_value )); then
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
        (( i++ ))
    done

    if (( expecting_value )); then
        return 0
    fi

    cur=${(Q)raw}

    if (( ! ended_options )) && [[ $cur == -* ]]; then
        for option in "${options[@]}"; do
            if [[ $option == "$cur"* ]]; then
                matches+=("$option")
            fi
        done
    elif (( ! seen_positional )); then
        while IFS= read -r line || [[ -n $line ]]; do
            [[ -n $line ]] || continue
            if [[ $line == "$cur"* ]]; then
                matches+=("$line")
            fi
        done < <(ronq --list 2>/dev/null)
    fi

    if (( ${#matches} == 0 )); then
        return 0
    fi
    compadd -- "${matches[@]}"
}

if (( ! $+functions[compdef] )); then
    autoload -Uz compinit
    compinit -i
fi
if (( $+functions[compdef] )); then
    compdef _ronq ronq
fi
