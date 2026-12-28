# ============================================================================
# 20-history.bash - Rich Bash history & ergonomic shell options (Git Bash)
# ============================================================================

case "$-" in
    *i*) ;;
    *) return 0 ;;
esac

export HISTSIZE=50000
export HISTFILESIZE=100000
export HISTCONTROL="ignoreboth:erasedups"
export HISTIGNORE="ls:ll:la:cd:pwd:bg:fg:history:clear:exit"
export HISTTIMEFORMAT="%F %T "

shopt -s histappend
shopt -s cmdhist
shopt -s checkwinsize
shopt -s globstar 2>/dev/null || true
shopt -s autocd 2>/dev/null || true
shopt -s cdspell 2>/dev/null || true
shopt -s dirspell 2>/dev/null || true

_win_history_sync() {
    history -a
}

if [[ "${PROMPT_COMMAND:-}" != *"_win_history_sync"* ]]; then
    if [ -n "${PROMPT_COMMAND:-}" ]; then
        PROMPT_COMMAND="_win_history_sync;${PROMPT_COMMAND}"
    else
        PROMPT_COMMAND="_win_history_sync"
    fi
fi
