# Shell integrations for tools that are installed.
# mise needs nothing here: its shims are on PATH. For its [env] support, add this to ~/.bashrc.d/mise.bash:
#   eval "$(mise activate bash)"

if command -v fzf >/dev/null 2>&1; then
    if [ -z "${FZF_DEFAULT_COMMAND:-}" ] && command -v fd >/dev/null 2>&1; then
        export FZF_DEFAULT_COMMAND='fd --type f --strip-cwd-prefix --hidden --exclude .git'
        export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
        export FZF_ALT_C_COMMAND='fd --type d --strip-cwd-prefix --hidden --exclude .git'
    fi
    # Starting programs is slow on Windows, so keep fzf's answer until fzf changes.
    _windev_cache="${LOCALAPPDATA:-$HOME/.cache}/WinDevBootstrap/cache/fzf.bash"
    if [ ! -s "$_windev_cache" ] || [ "$(command -v fzf)" -nt "$_windev_cache" ]; then
        mkdir -p "${_windev_cache%/*}"
        fzf --bash >"$_windev_cache" 2>/dev/null || rm -f "$_windev_cache"
    fi
    # shellcheck source=/dev/null
    [ -s "$_windev_cache" ] && . "$_windev_cache"
    unset _windev_cache
fi

command -v starship >/dev/null 2>&1 && eval "$(starship init bash)"
command -v direnv >/dev/null 2>&1 && eval "$(direnv hook bash)"
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"
