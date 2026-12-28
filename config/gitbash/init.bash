# WinDev Bootstrap: Git Bash setup, loaded from ~/.bashrc.
#
# This folder is replaced when the bootstrap updates it. Put your own settings in ~/.bashrc.d/*.bash:
# they are loaded last, so they win, and they are never changed or removed.
#
# PATH is deliberately not touched here. Git Bash inherits the Windows PATH, so it resolves the same
# programs as PowerShell.

case "$-" in
    *i*) ;;
    *) return 0 ;;
esac

_windev_dir="$(dirname "${BASH_SOURCE[0]}")"
for _windev_file in "$_windev_dir"/[0-9][0-9]-*.bash; do
    # shellcheck source=/dev/null
    [ -r "$_windev_file" ] && . "$_windev_file"
done

# Readline settings, unless you have your own.
[ -e "$HOME/.inputrc" ] || bind -f "$_windev_dir/inputrc"

for _windev_file in "$HOME"/.bashrc.d/*.bash; do
    case "${_windev_file##*/}" in
        # Installed there by earlier versions of the bootstrap, and superseded by the files above.
        10-path.bash | 20-history.bash | 30-tools.bash | 40-completions.bash | 50-aliases.bash) continue ;;
    esac
    # shellcheck source=/dev/null
    [ -r "$_windev_file" ] && . "$_windev_file"
done
unset _windev_dir _windev_file
