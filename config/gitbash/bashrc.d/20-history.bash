# History and shell options.

HISTSIZE=50000
HISTFILESIZE=100000
HISTCONTROL=ignoreboth:erasedups
HISTTIMEFORMAT='%F %T '

shopt -s histappend cmdhist checkwinsize
shopt -s globstar 2>/dev/null

# Save each command at once, so closing the window does not lose it.
case "${PROMPT_COMMAND:-}" in
    *'history -a'*) ;;
    *) PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}" ;;
esac

# 'ln -s' makes real Windows links when it can (Developer Mode or administrator).
case " ${MSYS:-} " in
    *winsymlinks*) ;;
    *) export MSYS="${MSYS:+$MSYS }winsymlinks:native" ;;
esac
