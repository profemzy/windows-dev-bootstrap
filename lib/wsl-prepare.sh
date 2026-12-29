#!/bin/bash
# Gets a distribution ready for linux/apply.sh. lib/Linux.ps1 copies it into WSL and runs it as root.
#
#   wsl-prepare.sh wait                       waits for an earlier run that is still finishing
#   wsl-prepare.sh systemd                    turns systemd on, unless /etc/wsl.conf says otherwise
#   wsl-prepare.sh user NAME chosen|derived   finds or creates the user, and makes it the default
#
# Answers are lines that start with "windev-". Everything else is for the log.
# "derived" means that NAME was made up from the Windows user name, so another one will do.

set -euo pipefail
export LC_ALL=C

ROOT="${WINDEV_ROOT:-}"                   # tests only
CONF="$ROOT/etc/wsl.conf"
COPIES="$ROOT/var/lib"
UNFINISHED="$ROOT/var/lib/windev-bootstrap-user"   # holds the name of a user that is being created
WAIT_SECONDS="${WINDEV_WAIT_SECONDS:-120}"

say() { echo "windev-$1=$2"; }
die() { echo "$1" >&2; exit 1; }

# conf_get <section> <key>: the value in wsl.conf. Names ignore case there, and the last one counts.
conf_get() {
    [ -f "$CONF" ] || return 0
    awk -v section="$1" -v key="$2" '
        { line = $0; sub(/\r$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line) }
        line ~ /^\[/ { inside = (tolower(line) ~ "^\\[[ \t]*" section "[ \t]*\\]"); next }
        inside && index(line, "=") {
            name = substr(line, 1, index(line, "=") - 1); gsub(/[ \t]/, "", name)
            if (tolower(name) != key) next
            value = substr(line, index(line, "=") + 1); sub(/[ \t]*#.*$/, "", value)
            gsub(/^[ \t"]+|[ \t"]+$/, "", value)
        }
        END { print value }
    ' "$CONF"
}

# conf_set <section> <key> <value>: changes one line and keeps the rest. The first change of a run makes a backup.
conf_set() {
    local new="$CONF.windev-new" backup
    if [ -f "$CONF" ]; then
        backup="$CONF.windev-$(date +%Y%m%d-%H%M%S)"
        if [ -z "${BACKED_UP:-}" ]; then
            cp -p -- "$CONF" "$backup"
            BACKED_UP=yes
            echo "Backed up /etc/wsl.conf to ${backup#"$ROOT"}"
            say changed "/etc/wsl.conf|${backup#"$ROOT"}"
        fi
        cp -p -- "$CONF" "$new"
    else
        : > "$new"
        chmod 644 "$new"
        BACKED_UP=yes
        say changed /etc/wsl.conf
    fi
    { [ ! -f "$CONF" ] || cat -- "$CONF"; } | awk -v section="$1" -v key="$2" -v value="$3" '
        function finish() { if (inside && !done) { print key "=" value; done = 1 } }
        {
            line = $0; sub(/\r$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
            if (line ~ /^\[/) {
                # Blank lines before the next section stay with that section.
                finish(); printf "%s", blank; blank = ""
                inside = (tolower(line) ~ "^\\[[ \t]*" section "[ \t]*\\]")
                print; next
            }
            if (inside && line == "") { blank = blank $0 "\n"; next }
            if (inside && index(line, "=")) {
                name = substr(line, 1, index(line, "=") - 1); gsub(/[ \t]/, "", name)
                if (tolower(name) == key) {
                    if (!done) { printf "%s", blank; blank = ""; print key "=" value; done = 1 }
                    next
                }
            }
            printf "%s", blank; blank = ""; print
        }
        END {
            finish(); printf "%s", blank
            if (!done) { if (NR) print ""; print "[" section "]"; print key "=" value }
        }
    ' > "$new"
    mv -f -- "$new" "$CONF"
}

# A new Ubuntu runs cloud-init on its first start. It may create a user that the owner of the PC asked for.
wait_for_first_start() {
    command -v cloud-init >/dev/null 2>&1 || return 0
    [ ! -e "$ROOT/etc/cloud/cloud-init.disabled" ] || return 0
    [ -d "$ROOT/run/systemd/system" ] || return 0
    echo "Waiting for the first start of Linux to finish"
    timeout "$WAIT_SECONDS" cloud-init status --wait >/dev/null 2>&1 || true
}

is_person() { # <name>: true for an account that belongs to a person
    local id
    id="$(getent passwd "$1" | cut -d: -f3)"
    [ -n "$id" ] && [ "$id" -ge 1000 ] && [ "$id" -lt 65534 ]
}

first_person() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false|sync)$/ { print $3, $1 }' | sort -n | head -1 | cut -d' ' -f2
}

is_taken() { getent passwd "$1" >/dev/null || getent group "$1" >/dev/null; }

# Creates a user, or finishes one that an earlier run started and could not finish.
create_user() { # <name>
    local group folder
    printf '%s\n' "$1" > "$UNFINISHED"
    # No password: "passwd" as root sets one later, and until then nobody can sign in with one.
    if is_person "$1"; then
        folder="$(getent passwd "$1" | cut -d: -f6)"
        if [ -n "$folder" ] && [ ! -d "$folder" ]; then
            cp -R -- "$ROOT/etc/skel" "$folder"
            chown -R "$1:" "$folder"
            chmod 750 "$folder"
        fi
    elif command -v adduser >/dev/null 2>&1; then
        adduser --quiet --disabled-password --gecos '' "$1" >&2
    else
        useradd --create-home --shell /bin/bash "$1" >&2
    fi
    # The groups that Ubuntu gives the user of a new WSL system.
    for group in adm cdrom sudo dip plugdev; do
        ! getent group "$group" >/dev/null || usermod -aG "$group" "$1" >&2
    done
}

set_up_user() { # <name> <chosen|derived>
    local name="$1" found unfinished=""
    if [ "$name" = root ] || ! [[ "$name" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then die "This is not a valid Linux user name"; fi
    wait_for_first_start
    [ ! -f "$UNFINISHED" ] || unfinished="$(head -c 40 -- "$UNFINISHED")"
    if [ -n "$unfinished" ] && is_person "$unfinished"; then
        echo "An earlier run did not finish creating the user $unfinished"
        name="$unfinished"
    elif ! is_person "$name"; then
        found=""
        [ "$2" = chosen ] || found="$(first_person)"
        if [ -n "$found" ]; then
            name="$found"
        elif is_taken "$name"; then
            [ "$2" = derived ] || die "Linux already uses the name $name for something else. Choose another Linux user name"
            name=dev
            ! is_taken "$name" || die "Choose a Linux user name in the options"
        fi
    fi
    if ! is_person "$name" || [ "$name" = "$unfinished" ]; then
        create_user "$name"
        echo "Created the Linux user $name, without a password"
        say created yes
    fi
    say user "$name"
    if [ "$(conf_get user default)" != "$name" ]; then conf_set user default "$name"; fi
    rm -f -- "$UNFINISHED"
    # The distribution was started with root as its default, whatever the file says now.
    say restart yes
}

turn_on_systemd() {
    local value
    [ ! -d "$ROOT/run/systemd/system" ] || return 0
    command -v systemctl >/dev/null 2>&1 || { echo "This distribution has no systemd"; return 0; }
    value="$(conf_get boot systemd)"
    case "${value,,}" in
        "") conf_set boot systemd true; echo "Turned on systemd in /etc/wsl.conf"; say restart yes ;;
        true|1) say restart yes ;;
        *) echo "systemd is turned off in /etc/wsl.conf, and that was kept. Services such as Docker will not start by themselves"; say systemd kept-off ;;
    esac
}

wait_for_earlier_run() {
    local waited=0
    # The brackets keep the pattern from matching this command itself.
    while pgrep -f 'bash [^ ]*/var/lib/windev-bootstrap[.][^/ ]*/apply[.]sh' >/dev/null 2>&1; do
        [ "$waited" -gt 0 ] || echo "An earlier run is still finishing in Linux. Waiting for it"
        [ "$waited" -lt "$WAIT_SECONDS" ] || die "An earlier run is still busy in Linux. Try again in a few minutes"
        sleep 2
        waited=$((waited + 2))
    done
    # Copies that a run could not remove, for example because the PC was turned off.
    find "$COPIES" -maxdepth 1 -type d -name 'windev-bootstrap.????????' -mmin +1440 -exec rm -rf -- {} + 2>/dev/null || true
}

case "${1:-}" in
    wait) wait_for_earlier_run ;;
    systemd) turn_on_systemd ;;
    user) set_up_user "${2:-}" "${3:-}"; turn_on_systemd ;;
    *) die "Unknown request" ;;
esac
