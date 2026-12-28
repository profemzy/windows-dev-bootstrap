# Shorthands, defined only for installed programs and only where the name is free.

_windev_alias() { # name, program, expansion
    command -v "$2" >/dev/null 2>&1 || return 0
    type -t "$1" >/dev/null 2>&1 && ! alias "$1" >/dev/null 2>&1 && return 0
    # shellcheck disable=SC2139
    alias "$1=$3"
}

if command -v eza >/dev/null 2>&1; then
    # Git for Windows predefines ll with plain ls.
    alias ll='eza -l --git --group-directories-first --icons=auto'
    alias la='eza -la --git --group-directories-first --icons=auto'
    alias lt='eza --tree --level=2 --icons=auto'
fi

_windev_alias gs git 'git status -sb'
_windev_alias gd git 'git diff'
_windev_alias gds git 'git diff --staged'
_windev_alias glog git 'git log --oneline --graph --decorate -n 20'
_windev_alias lg lazygit lazygit
_windev_alias lzd lazydocker lazydocker

_windev_alias d docker docker
_windev_alias dc docker 'docker compose'
_windev_alias dps docker 'docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"'

_windev_alias k kubectl kubectl
_windev_alias kgp kubectl 'kubectl get pods'
_windev_alias kgs kubectl 'kubectl get services'
_windev_alias kgn kubectl 'kubectl get nodes -o wide'
_windev_alias kctx kubectx kubectx
_windev_alias kns kubens kubens
_windev_alias tf terraform terraform
alias k >/dev/null 2>&1 && complete -o default -F _windev_complete k
unset -f _windev_alias

if [ -n "${WINDEV_PROJECTS:-}" ] && ! type -t proj >/dev/null 2>&1; then
    proj() { cd "$(cygpath -u "$WINDEV_PROJECTS")" || return; }
fi

# Linux tools in WSL. WINDEV_WSL_DISTRO is set when the bootstrap installs them in a distribution.
# Without the two MSYS variables, Git Bash would turn arguments such as /mnt/c/x or /etc/hosts into
# Windows paths. '--exec' skips the Linux shell, so arguments arrive exactly as given.
if [ -n "${WINDEV_WSL_DISTRO:-}" ] && command -v wsl.exe >/dev/null 2>&1; then
    _windev_wsl() {
        MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' wsl.exe --distribution "$WINDEV_WSL_DISTRO" --exec "$@"
    }
    for _windev_tool in ansible ansible-playbook ansible-galaxy ansible-vault ansible-inventory ansible-doc rsync; do
        type -t "$_windev_tool" >/dev/null 2>&1 || eval "$_windev_tool() { _windev_wsl $_windev_tool \"\$@\"; }"
    done
    unset _windev_tool
fi
