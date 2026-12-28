# ============================================================================
# 40-completions.bash - Cached Bash completions for Dev & DevOps CLIs
# ============================================================================

case "$-" in
    *i*) ;;
    *) return 0 ;;
esac

_win_load_completion() {
    local name="$1"
    shift
    command -v "$name" &>/dev/null || return 0

    local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/win-gitbash-completions"
    local cache_file="${cache_dir}/${name}.bash"
    local bin_path
    bin_path="$(command -v "$name")"

    mkdir -p "$cache_dir"
    if [ ! -f "$cache_file" ] || [ "$bin_path" -nt "$cache_file" ]; then
        "$@" > "$cache_file" 2>/dev/null || { rm -f "$cache_file"; return 0; }
    fi
    # shellcheck disable=SC1090
    [ -s "$cache_file" ] && source "$cache_file"
}

_win_load_completion kubectl kubectl completion bash
_win_load_completion helm helm completion bash
_win_load_completion docker docker completion bash
_win_load_completion gh gh completion -s bash
_win_load_completion glab glab completion -s bash
_win_load_completion rustup rustup completions bash
_win_load_completion cargo rustup completions bash cargo
_win_load_completion uv uv generate-shell-completion bash
_win_load_completion k9s k9s completion bash
_win_load_completion flux flux completion bash
_win_load_completion argocd argocd completion bash

if command -v kubectl &>/dev/null && declare -F __start_kubectl >/dev/null 2>&1; then
    complete -o default -F __start_kubectl k
fi

unset -f _win_load_completion
