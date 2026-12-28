#!/bin/bash
# ARC_FILE: wrk/tf.sh
# =============================================================================
# arc — personal workflow toolset
# wrk/tf.sh
# Version: 1.2
# =============================================================================
# Moves the directory ~/tf between this computer and a remote computer.
#
# Usage:
#   bash wrk/tf.sh up   [ssh-host]    this computer -> remote computer
#   bash wrk/tf.sh down [ssh-host]    remote computer -> this computer
#
# The default host is "ara". Run it on Ubuntu or macOS, never on the server.
# It asks no questions; SSH must work without typing a password.
#
# The copy arrives under a temporary name, is compared with the source by
# SHA-256, and only then becomes ~/tf. The source is deleted last: only files
# that were verified and are still unchanged, then the empty directories.
#
# Requirements: run only one transfer at a time, on all computers together, and
# do not change ~/tf on either computer during a transfer. There is no lock.
# The script detects most violations and then keeps the source. Two remain:
#   - a change between the last check of a file and its deletion;
#   - an empty ~/tf created at the destination between the last check and the
#     rename, which is replaced. A ~/tf with content is never replaced.
#
# Verified: file names, file content, and the owner's execute permission.
# scp -p also copies other permission bits and times; these are not compared.
# Hard links arrive as separate files. Extended attributes, ACLs and macOS
# tags are not transferred.
#
# Exit codes:
#   0  moved
#   1  not moved, or the result is unclear; the message says which
#   2  wrong usage
#   3  moved, but the source could not be deleted completely
#
# Compatible with Bash 3.2 or newer.

# shellcheck disable=SC2154,SC2088

set -euo pipefail
export LC_ALL=C

usage() {
    echo "Usage: $0 up|down [ssh-host]" >&2
    exit 2
}

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

# -----------------------------------------------------------------------------
# Functions named side_* run on either computer, in the home directory. run_on
# sends them to Bash there. They use: tf_name, tf_dir, stage, machine.
# Deletions use only paths that start with ./ below the home directory.
# -----------------------------------------------------------------------------

side_hash() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$@"
    else
        shasum -a 256 "$@"
    fi
}

side_check_tools() {
    if ! command -v sha256sum >/dev/null 2>&1 &&
            ! command -v shasum >/dev/null 2>&1; then
        echo "ERROR: no SHA-256 tool (sha256sum or shasum) on $machine." >&2
        return 1
    fi
    if ! command -v scp >/dev/null 2>&1; then
        echo "ERROR: scp is not installed on $machine." >&2
        return 1
    fi
    if ! mv --version 2>/dev/null | grep -q GNU &&
            ! command -v perl >/dev/null 2>&1; then
        echo "ERROR: neither GNU mv nor perl is installed on $machine." >&2
        return 1
    fi
}

# Enters ./$tf_dir and refuses links, special files and unsupported names.
side_enter_valid_tree() {
    local found
    if [[ -L "./$tf_dir" || ! -d "./$tf_dir" ]]; then
        echo "ERROR: ~/$tf_dir on $machine does not exist or is not a real directory." >&2
        return 1
    fi
    cd "./$tf_dir"
    found="$(find . ! -type d ! -type f -print)"
    if [[ -n "$found" ]]; then
        echo "ERROR: ~/$tf_dir on $machine contains links or special files:" >&2
        echo "$found" >&2
        return 1
    fi
    found="$(find . -name '*[[:cntrl:]\\]*' -print)"
    if [[ -n "$found" ]]; then
        echo "ERROR: file names with control characters or backslashes on $machine:" >&2
        echo "$found" >&2
        return 1
    fi
}

side_check_source() {
    local found
    side_enter_valid_tree
    found="$(find . -type f -print)"
    if [[ -z "$found" ]]; then
        echo "ERROR: ~/$tf_name on $machine contains no files." >&2
        return 1
    fi
}

side_check_destination() {
    if [[ -e "./$tf_name" || -L "./$tf_name" ]]; then
        echo "ERROR: ~/$tf_name already exists on $machine. Nothing was overwritten." >&2
        return 1
    fi
}

# One line per directory (D), file with its SHA-256 (F), executable file (X).
# These lines cannot describe other objects, so the tree is validated each time.
side_manifest() {
    side_enter_valid_tree
    {
        find . -type d -print | sed 's/^/D /'
        find . -type f -exec bash -c "$(declare -f side_hash)"'
            side_hash "$@"' bash {} + | sed 's/^/F /'
        find . -type f -perm -100 -print | sed 's/^/X /'
    } | sort
}

side_make_stage() {
    local path
    path="$(mktemp -d "$HOME/.${tf_name}_incoming.XXXXXX")"
    basename "$path"
}

# Renames the verified copy. If ~/tf appears after the check, the rename itself
# still refuses a directory with content, a file or a link. Only an empty
# directory would be replaced. BSD mv has no -T, hence perl.
side_publish() {
    side_check_destination
    if mv --version 2>/dev/null | grep -q GNU; then
        mv -T "./$stage/$tf_name" "./$tf_name"
    else
        perl -e 'rename($ARGV[0], $ARGV[1]) or die "rename failed: $!\n"' \
            "./$stage/$tf_name" "./$tf_name"
    fi
    rmdir "./$stage"
}

side_remove_stage() {
    [[ -d "./$stage" && ! -L "./$stage" ]] || return 0
    find "./$stage" ! -type d -exec rm -f -- {} +
    find "./$stage" -depth -type d -exec rmdir {} \;
    [[ ! -e "./$stage" ]]
}

# side_is_unchanged name sha256 yes|no    in the current directory
side_is_unchanged() {
    local executable=no
    [[ -f "./$1" && ! -L "./$1" ]] || return 1
    [[ -z "$(find "./$1" -prune -perm -100 -print)" ]] || executable=yes
    [[ "$executable" == "$3" ]] || return 1
    [[ "$(side_hash "./$1" </dev/null)" == "$2  ./$1" ]]
}

# Reads the verified manifest from standard input. Each deletion first enters
# the parent directory and compares its physical path, so that a directory
# replaced by a link cannot lead outside the source.
side_delete_source() {
    local manifest line rest path parent home root executable i
    local dirs=()
    manifest="$(cat)"
    home="$(pwd -P)"
    if [[ -L "./$tf_dir" ]] || ! cd "./$tf_dir"; then
        echo "ERROR: ~/$tf_dir on $machine was replaced. Nothing was deleted." >&2
        return 3
    fi
    root="$(pwd -P)"
    # macOS may report the name in different letter case.
    if [[ "${root%/*}" != "$home" ||
            "$(tr '[:upper:]' '[:lower:]' <<<"${root##*/}")" != \
            "$(tr '[:upper:]' '[:lower:]' <<<"$tf_dir")" ]]; then
        echo "ERROR: ~/$tf_dir on $machine was replaced. Nothing was deleted." >&2
        return 3
    fi
    while IFS= read -r line; do
        case "$line" in
            "D "*) dirs+=("${line#D }") ;;
            "F "*)
                rest="${line#F }"
                path="${rest#*  }"
                parent="$root$(dirname "${path#.}" | sed 's,^/$,,')"
                executable=no
                if grep -Fxq -e "X $path" <<<"$manifest"; then
                    executable=yes
                fi
                (
                    cd "$parent" 2>/dev/null &&
                        [[ "$(pwd -P)" == "$parent" ]] &&
                        side_is_unchanged "${path##*/}" "${rest%%  *}" "$executable" &&
                        rm -f -- "./${path##*/}"
                ) || true
                ;;
        esac
    done <<<"$manifest"
    # The manifest is sorted, so the reverse order removes children first.
    for ((i = ${#dirs[@]} - 1; i >= 1; i--)); do
        path="${dirs[i]}"
        parent="$root$(dirname "${path#.}" | sed 's,^/$,,')"
        (
            cd "$parent" 2>/dev/null &&
                [[ "$(pwd -P)" == "$parent" ]] &&
                rmdir "./${path##*/}" 2>/dev/null
        ) || true
    done
    cd "$home"
    rmdir "./$tf_dir" 2>/dev/null || true
    if [[ -e "./$tf_dir" || -L "./$tf_dir" ]]; then
        echo "Not deleted on $machine, because it is new, changed or protected:" >&2
        find "./$tf_dir" -print >&2
        return 3
    fi
}

# run_on local|remote function [manifest]
run_on() {
    local where="$1" call="$2" manifest="${3:-}" label="this computer"
    [[ "$where" == local ]] || label="$host"
    {
        declare -f side_hash side_check_tools side_enter_valid_tree side_check_source \
            side_check_destination side_manifest side_make_stage side_publish \
            side_remove_stage side_is_unchanged side_delete_source
        echo "set -euo pipefail"
        echo "export LC_ALL=C"
        printf 'tf_name=%q\ntf_dir=%q\nstage=%q\nmachine=%q\n' \
            "$tf_name" "$tf_dir" "$stage" "$label"
        # shellcheck disable=SC2016
        echo 'cd "${HOME:?}"'
        # Output before this line comes from shell startup files.
        echo "echo TF_BEGIN"
        if [[ -n "$manifest" ]]; then
            printf "%s <<'TF_END'\n%s\nTF_END\n" "$call" "$manifest"
        else
            echo "$call </dev/null"
        fi
    } | if [[ "$where" == local ]]; then
        bash -s
    else
        ssh "${ssh_options[@]}" "$host" "bash -s"
    fi | awk 'begun { print } $0 == "TF_BEGIN" { begun = 1 }'
}

# shellcheck disable=SC2329
on_exit() {
    local status=$?
    trap - EXIT INT TERM HUP
    case "$phase" in
        copying)
            if [[ -n "$stage" ]]; then
                tf_dir="$tf_name"
                if run_on "$to" side_remove_stage; then
                    echo "The incomplete copy was removed from $to_label." >&2
                else
                    echo "An incomplete copy may remain on $to_label: ~/$stage" >&2
                fi
            fi
            echo "Not moved. This script did not change ~/$tf_name on $from_label." >&2
            ;;
        publishing)
            echo "UNCLEAR: the copy was verified, but its final state on $to_label could not be confirmed." >&2
            echo "Check ~/$tf_name and ~/$stage there." >&2
            echo "This script did not change ~/$tf_name on $from_label." >&2
            [[ "$status" -ne 0 ]] || status=1
            ;;
        deleting)
            echo "The verified copy is complete: ~/$tf_name on $to_label." >&2
            echo "~/$tf_name on $from_label was not deleted completely. Check it before the next transfer." >&2
            status=3
            ;;
    esac
    exit "$status"
}

# -----------------------------------------------------------------------------

[[ $# -ge 1 && $# -le 2 ]] || usage
direction="$1"
host="${2:-ara}"
# Fixed on purpose. wrk/test_tf.sh tests a copy in which this line differs.
tf_name="tf"
tf_dir="$tf_name"
stage="none"
phase="checking"
ssh_options=(-o BatchMode=yes -o ConnectTimeout=10
    -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

host_pattern='^[A-Za-z0-9][A-Za-z0-9._@-]*$'
[[ "$host" =~ $host_pattern ]] || fail "invalid host: $host"

case "$direction" in
    up)   from=local;  to=remote; from_label="this computer"; to_label="$host" ;;
    down) from=remote; to=local;  from_label="$host"; to_label="this computer" ;;
    *) usage ;;
esac

for tool in ssh scp; do
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is not installed on this computer."
done

if [[ -d "$HOME/$tf_name" ]]; then
    local_tf="$(cd "$HOME/$tf_name" && pwd -P)"
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
    case "$(pwd -P)/" in
        "$local_tf"/*) fail "leave ~/$tf_name before running this script." ;;
    esac
    case "$script_dir/" in
        "$local_tf"/*) fail "this script must not be stored in ~/$tf_name." ;;
    esac
fi

echo "Moving ~/$tf_name from $from_label to $to_label."

run_on local side_check_tools || exit 1
remote_status=0
run_on remote side_check_tools || remote_status=$?
if [[ "$remote_status" -eq 255 ]]; then
    fail "cannot connect to $host without a password. Nothing was changed."
elif [[ "$remote_status" -ne 0 ]]; then
    exit 1
fi
run_on "$from" side_check_source || exit 1
run_on "$to" side_check_destination || exit 1

stage=""
trap on_exit EXIT
trap 'exit 130' INT TERM HUP
phase="copying"

before="$(run_on "$from" side_manifest)" || fail "could not read all files on $from_label."
file_count="$(grep -c '^F ' <<<"$before")" || fail "the file list of $from_label is empty."

new_stage="$(run_on "$to" side_make_stage)" || fail "could not create a temporary directory on $to_label."
stage_pattern="^\\.${tf_name}_incoming\\.[A-Za-z0-9]+\$"
[[ "$new_stage" =~ $stage_pattern ]] || fail "unexpected temporary directory name on $to_label."
stage="$new_stage"

echo "Copying $file_count files..."
if [[ "$direction" == up ]]; then
    scp -pqr "${ssh_options[@]}" "$HOME/$tf_name" "$host:$stage/" </dev/null ||
        fail "copying failed."
else
    scp -pqr "${ssh_options[@]}" "$host:$tf_name" "$HOME/$stage/" </dev/null ||
        fail "copying failed."
fi

echo "Verifying with SHA-256..."
tf_dir="$stage/$tf_name"
copied="$(run_on "$to" side_manifest)" || fail "could not read the copy on $to_label."
tf_dir="$tf_name"
after="$(run_on "$from" side_manifest)" || fail "could not read the source again on $from_label."

if [[ "$before" != "$after" ]]; then
    echo "ERROR: the source changed during the transfer (< before, > after):" >&2
    diff <(echo "$before") <(echo "$after") >&2 || true
    exit 1
fi
if [[ "$before" != "$copied" ]]; then
    echo "ERROR: the copy differs from the source (< source, > copy):" >&2
    diff <(echo "$before") <(echo "$copied") >&2 || true
    exit 1
fi
echo "Verified: $file_count files are identical."

phase="publishing"
run_on "$to" side_publish || exit 1
final="$(run_on "$to" side_manifest)" || exit 1
if [[ "$before" != "$final" ]]; then
    echo "ERROR: ~/$tf_name on $to_label differs from the source (< source, > destination):" >&2
    diff <(echo "$before") <(echo "$final") >&2 || true
    exit 1
fi

phase="deleting"
run_on "$from" side_delete_source "$before" || exit 3

phase="done"
echo "Source deleted on $from_label."
echo "SUCCESS: ~/$tf_name is now on $to_label ($file_count files)."
