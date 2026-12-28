# Tab completion. These programs all answer the same hidden '__complete' command, so one function serves
# them all and nothing runs until you press Tab.

_windev_complete() {
    local line="${COMP_LINE:0:COMP_POINT}" cur='' out directive value
    local -a words=()
    # Split on blanks only. Bash's own COMP_WORDS also splits at ':' and '='.
    read -ra words <<<"$line"
    case "$line" in
        *[[:space:]]) ;;
        *) cur="${words[${#words[@]} - 1]}"; unset "words[${#words[@]}-1]" ;;
    esac

    out="$("$1" __complete "${words[@]:1}" "$cur" 2>/dev/null)" || return 0
    out="${out//$'\r'/}"
    directive="${out##*:}"
    case "$directive" in '' | *[!0-9]*) return 0 ;; esac
    # 1 is an error; 8 and 16 ask for file names, which '-o default' offers when nothing is returned.
    ((directive & 25)) && return 0
    ((directive & 2)) && compopt -o nospace 2>/dev/null

    # Readline replaces only the part after the last ':' or '='.
    local prefix=''
    case "$cur" in *[:=]*) prefix="${cur%"${cur##*[:=]}"}" ;; esac
    local typed="${cur#"$prefix"}"

    COMPREPLY=()
    while IFS= read -r value; do
        value="${value%%$'\t'*}"
        case "$value" in
            '' | :* | _activeHelp_*) continue ;;
            "$cur"*) COMPREPLY+=("${value#"$prefix"}") ;;
            # For '--output=' the program answers 'json', without the flag.
            "$typed"*) COMPREPLY+=("$value") ;;
        esac
    done <<<"$out"
}

complete -o default -F _windev_complete \
    kubectl helm kustomize k9s stern kind k3d minikube argocd flux eksctl \
    docker podman gh glab trivy cosign syft grype gitleaks hcloud doctl rclone

command -v terraform >/dev/null 2>&1 && complete -C terraform terraform
command -v aws_completer >/dev/null 2>&1 && complete -C aws_completer aws
