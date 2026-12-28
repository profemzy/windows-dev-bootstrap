# ============================================================================
# 30-tools.bash - Initialize modern CLI tools in interactive Git Bash
# ============================================================================

case "$-" in
    *i*) ;;
    *) return 0 ;;
esac

# mise (polyglot runtime version manager)
if command -v mise &>/dev/null; then
    eval "$(mise activate bash)"
fi

# direnv (per-directory environment variables)
if command -v direnv &>/dev/null; then
    eval "$(direnv hook bash)"
fi

# fzf (fuzzy finder keybindings & completion)
if command -v fzf &>/dev/null; then
    if fzf --bash &>/dev/null; then
        eval "$(fzf --bash)"
    fi

    if command -v fd &>/dev/null; then
        export FZF_DEFAULT_COMMAND='fd --type f --strip-cwd-prefix --hidden --follow --exclude .git'
        export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
        export FZF_ALT_C_COMMAND='fd --type d --strip-cwd-prefix --hidden --follow --exclude .git'
    fi
fi

# zoxide (smarter cd)
if command -v zoxide &>/dev/null; then
    eval "$(zoxide init bash)"
fi

# starship (fast Developer/DevOps/SRE prompt)
if command -v starship &>/dev/null; then
    if [ -z "${STARSHIP_CONFIG:-}" ] && [ -f "$HOME/.config/starship.toml" ]; then
        export STARSHIP_CONFIG="$HOME/.config/starship.toml"
    fi
    eval "$(starship init bash)"
fi
