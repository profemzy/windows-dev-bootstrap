# ============================================================================
# 10-path.bash - Idempotent PATH & environment setup for Git Bash on Windows
# ============================================================================

_win_path_prepend() {
    local dir="$1"
    [ -d "$dir" ] || return 0
    case ":$PATH:" in
        *":$dir:"*) ;;
        *) export PATH="$dir:$PATH" ;;
    esac
}

# Resolve Dev Drive path inside MSYS2/Git Bash (defaults to /d)
_dev_drive_unix="/d"
if [ -n "${DEV_DRIVE_ROOT:-}" ] && command -v cygpath &>/dev/null; then
    _dev_drive_unix="$(cygpath -u "${DEV_DRIVE_ROOT}")"
fi

# Convert Windows-style CARGO_HOME / GOPATH if inherited from Windows user env
if [ -n "${CARGO_HOME:-}" ] && command -v cygpath &>/dev/null; then
    _win_path_prepend "$(cygpath -u "${CARGO_HOME}")/bin"
else
    _win_path_prepend "$HOME/.cargo/bin"
fi

if [ -n "${GOPATH:-}" ] && command -v cygpath &>/dev/null; then
    _win_path_prepend "$(cygpath -u "${GOPATH}")/bin"
else
    _win_path_prepend "$HOME/go/bin"
fi

_win_path_prepend "$_dev_drive_unix/Tools/bin"
_win_path_prepend "$HOME/.bun/bin"
_win_path_prepend "$HOME/.opencode/bin"
if [ -n "${MISE_DATA_DIR:-}" ] && command -v cygpath &>/dev/null; then
    _win_path_prepend "$(cygpath -u "${MISE_DATA_DIR}")/shims"
else
    _win_path_prepend "$HOME/AppData/Local/mise/shims"
fi
_win_path_prepend "$HOME/.local/bin"

unset -f _win_path_prepend
unset _dev_drive_unix

# Respect XDG base directories for cross-platform CLI parity
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"

# Default editor
if command -v nvim &>/dev/null; then
    export EDITOR="${EDITOR:-nvim}"
    export VISUAL="${VISUAL:-nvim}"
fi

# Native Windows symlinks in Git Bash / MSYS2 (requires Windows Developer Mode)
export MSYS="winsymlinks:nativestrict"
