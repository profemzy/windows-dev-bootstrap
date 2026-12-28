# ============================================================================
# 50-aliases.bash - Developer, DevOps/SRE, and Windows Dev Drive aliases
# ============================================================================

case "$-" in
    *i*) ;;
    *) return 0 ;;
esac

# Modern file listing (eza)
if command -v eza &>/dev/null; then
    alias ls='eza --group-directories-first --icons=auto'
    alias ll='eza -lh --git --group-directories-first --icons=auto'
    alias la='eza -lah --git --group-directories-first --icons=auto'
    alias lt='eza --tree --level=2 --icons=auto'
else
    alias ll='ls -alFh --color=auto'
    alias la='ls -A --color=auto'
fi

# Windows clipboard helpers
if command -v clip.exe &>/dev/null; then
    alias pbcopy='clip.exe'
fi
if command -v pwsh.exe &>/dev/null; then
    alias pbpaste='pwsh.exe -NoProfile -Command Get-Clipboard'
elif command -v powershell.exe &>/dev/null; then
    alias pbpaste='powershell.exe -NoProfile -Command Get-Clipboard'
fi

# Git & TUI shortcuts
alias gs='git status -sb'
alias gd='git diff'
alias gds='git diff --staged'
alias gl='git log --oneline --graph --decorate -n 20'
command -v lazygit &>/dev/null && alias lg='lazygit'
command -v lazydocker &>/dev/null && alias ld='lazydocker'

# Docker, Kubernetes, and Terraform shortcuts
alias d='docker'
alias dc='docker compose'
alias dps='docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"'

alias k='kubectl'
alias kgp='kubectl get pods'
alias kgs='kubectl get svc'
alias kgn='kubectl get nodes -o wide'
alias kga='kubectl get all'
command -v kubectx &>/dev/null && alias kctx='kubectx'
command -v kubens &>/dev/null && alias kns='kubens'
alias tf='terraform'

# Native Windows SRE tool shortcuts
command -v trip &>/dev/null && alias mtr='trip'
command -v doggo &>/dev/null && alias dig='doggo'

# Linux & Bash utilities via WSL 2 (Ubuntu-26.04: ansible, rsync)
if command -v wsl.exe &>/dev/null; then
    _windev_wsl_distro="${WINDEV_WSL_DISTRO:-Ubuntu-26.04}"
    alias ansible="wsl.exe -d ${_windev_wsl_distro} -- ansible"
    alias ansible-playbook="wsl.exe -d ${_windev_wsl_distro} -- ansible-playbook"
    alias ansible-galaxy="wsl.exe -d ${_windev_wsl_distro} -- ansible-galaxy"
    alias ansible-vault="wsl.exe -d ${_windev_wsl_distro} -- ansible-vault"
    alias ansible-lint="wsl.exe -d ${_windev_wsl_distro} -- ansible-lint"
    alias rsync="wsl.exe -d ${_windev_wsl_distro} -- rsync"
    unset _windev_wsl_distro
fi

# Dev Drive quick navigation (honors DEV_DRIVE_ROOT, defaults to /d)
_windev_drive_unix="/d"
if [ -n "${DEV_DRIVE_ROOT:-}" ] && command -v cygpath &>/dev/null; then
    _windev_drive_unix="$(cygpath -u "${DEV_DRIVE_ROOT}")"
fi
alias dev="cd '${_windev_drive_unix}/Projects'"
alias tools="cd '${_windev_drive_unix}/Tools'"
unset _windev_drive_unix

# Safety & navigation
alias ..='cd ..'
alias ...='cd ../..'
alias grep='grep --color=auto'
