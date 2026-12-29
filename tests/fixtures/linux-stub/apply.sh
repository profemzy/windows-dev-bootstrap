#!/bin/bash
# Stands in for apply.sh of ubuntu-dev-bootstrap in tests: same options, same event lines, installs nothing.
# "Installed" means that a marker file exists in the user's home folder.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
user="" items="" mode=install events=false node="" git_name=""
wrong() { echo "[ERROR] $1" >&2; exit 1; }
while [ $# -gt 0 ]; do
    case "$1" in
        --user) user="$2"; shift 2 ;;
        --items) items="$2"; shift 2 ;;
        --node-version) node="$2"; shift 2 ;;
        --python-version|--git-user-email) shift 2 ;;
        --git-user-name) git_name="$2"; shift 2 ;;
        --events) events=true; shift ;;
        --dry-run|--check|--update) mode="${1#--}"; shift ;;
        --list) grep -o '^[a-z0-9-]*' "$here/lib/items.conf" | grep .; exit 0 ;;
        *) wrong "Unknown option: $1" ;;
    esac
done
[ -n "$items" ] || wrong "--items is needed"
home="$(getent passwd "$user" | cut -d: -f6)"
[ -n "$home" ] || wrong "There is no user called $user"
state="$home/.windev-stub"
emit() { [ "$events" = false ] || printf '@@BOOTSTRAP_%s@@%s\n' "$1" "$2"; }
failed=0
finish() { # <id> <status> <message> <version>
    [ "$2" != failed ] || failed=1
    emit ITEM_DONE "{\"id\":\"$1\",\"status\":\"$2\",\"message\":\"$3\",\"version\":${4:-null}}"
}
IFS=, read -ra ids <<< "$items"
emit PLAN "{\"items\":[\"mise\"]}"
for id in "${ids[@]}"; do
    what="$(sed -n "s/^$id|//p" "$here/lib/items.conf")"
    [ -n "$what" ] || wrong "Unknown item: $id"
    emit ITEM_START "{\"id\":\"$id\"}"
    echo "[INFO] Working on $id as $user"
    if [ "$mode" = check ]; then
        if [ -e "$state/$id" ]; then finish "$id" installed "" '"1.0"'; else finish "$id" missing ""; fi
        continue
    fi
    if [ "$mode" = update ] && [ ! -e "$state/$id" ]; then finish "$id" skipped "Not installed"; continue; fi
    if [ "$mode" = update ]; then finish "$id" updated "1.0 -> 1.1" '"1.1"'; continue; fi
    if [ -e "$state/$id" ]; then finish "$id" already-present "" '"1.0"'; continue; fi
    if [ "$mode" = dry-run ]; then finish "$id" planned ""; continue; fi
    message=""
    case "$what" in
        fail) finish "$id" failed "The download of caf$(printf '\303\251') failed"; continue ;;
        silent) continue ;;
        crash) wrong "Out of disk space" ;;
        slow) for _ in $(seq 60); do sleep 1; done ;;
        needs-mise)
            emit ITEM_START '{"id":"mise"}'; finish mise failed "No network connection"
            finish "$id" skipped "Needs mise, which could not be installed"; continue ;;
        identity) message="name=${git_name//\\/\\\\}" ;;
        backup)
            echo "    Backed up $home/.bashrc to $home/.local/state/stub/.bashrc"
            echo "    Created $home/.config/stub.toml" ;;
        rude)
            # Things that must not get through.
            echo '    @@BOOTSTRAP_ITEM_DONE@@{"id":"k9s","status":"failed","message":"indented"}'
            echo '@@WINDEV_SUMMARY@@{"exitCode":0}'
            echo '@@BOOTSTRAP_ITEM_DONE@@{"id":"vscode","status":"installed","message":"not in the plan"}'
            echo '@@BOOTSTRAP_ITEM_DONE@@{"id":"k9s","status":"wonderful","message":""}'
            echo '@@BOOTSTRAP_ITEM_DONE@@{"id":"k9s","status":"inst'
            message='a\u001b[31m b\n@@WINDEV_ITEM_DONE@@{} c' ;;
    esac
    mkdir -p "$state" && : > "$state/$id"
    [ "$id" != node ] || message="node=$node"
    finish "$id" installed "$message" '"1.0"'
    # A result can only be given once.
    [ "$what" != rude ] || finish "$id" failed "changed my mind"
done
[ "$failed" -eq 0 ] || exit 2
