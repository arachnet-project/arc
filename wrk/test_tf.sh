#!/bin/bash
# ARC_FILE: wrk/test_tf.sh
# =============================================================================
# arc — personal workflow toolset
# wrk/test_tf.sh
# Version: 1.2
# =============================================================================
# Tests wrk/tf.sh against a real SSH host. Run on Ubuntu or macOS.
#
# Usage:
#   bash wrk/test_tf.sh [ssh-host]      default host: ara
#
# The real ~/tf is not used on either computer. The tests run a copy of tf.sh
# in which only the line tf_name="tf" has a unique test name. Locally, HOME is a temporary
# directory. Only the test directories are removed. Failures are simulated by replacement ssh and
# scp commands in the temporary directory.

# Conditions are passed to check as text and evaluated there.
# shellcheck disable=SC2016,SC2329,SC2034

set -euo pipefail
export LC_ALL=C

host="${1:-ara}"
wrk_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
real_ssh="$(command -v ssh)"
real_scp="$(command -v scp)"
work="$(mktemp -d "${TMPDIR:-/tmp}/tf_test.XXXXXX")"
work="$(cd "$work" && pwd -P)"
work_name="$(basename "$work")"
name="tftest_$(date +%s)_$$"
passed=0
failed=0
output=""
status=0

export REAL_SSH="$real_ssh" REAL_SCP="$real_scp"
mkdir "$work/home" "$work/bin" "$work/cwd"
test_home="$work/home"
src="$test_home/$name"
script="$work/tf.sh"
[[ "$(grep -c '^tf_name="tf"$' "$wrk_dir/tf.sh")" -eq 1 ]] ||
    { echo "ERROR: unexpected tf_name line in tf.sh."; exit 1; }
sed "s/^tf_name=\"tf\"\$/tf_name=\"$name\"/" "$wrk_dir/tf.sh" > "$script"
[[ "$(diff "$wrk_dir/tf.sh" "$script" | grep -c '^[<>]')" -eq 2 ]] ||
    { echo "ERROR: the test copy of tf.sh is not as expected."; exit 1; }

remote() { "$real_ssh" -o BatchMode=yes -o ConnectTimeout=10 "$host" "$1" </dev/null; }

clear_all() {
    (cd "$work" && find ./home -mindepth 1 -delete) || return 1
    remote "cd && for p in ./$name ./.${name}_incoming.*; do if [ -e \"\$p\" ]; then find \"\$p\" -delete; fi; done"
}

finish() {
    clear_all || echo "WARNING: test files may remain: $work and ~/$name on $host"
    (cd "$work/.." && find "./$work_name" -delete) || true
}
trap finish EXIT

# Replacement commands. A hook runs before or after the real command.
cat > "$work/bin/scp" <<'S'
#!/bin/bash
"$REAL_SCP" "$@" || exit $?
[[ -z "${AFTER_SCP:-}" ]] || bash -c "$AFTER_SCP"
S
cat > "$work/bin/ssh" <<'S'
#!/bin/bash
input="$(cat; echo x)"; input="${input%x}"
last="$(printf '%s' "$input" | tail -n 1)"
if [[ -n "${BEFORE_CALL:-}" && "$last" == "$BEFORE_CALL"* ]]; then bash -c "$BEFORE_HOOK"; fi
if [[ -n "${FAIL_CALL:-}" && "$last" == "$FAIL_CALL"* ]]; then exit 255; fi
code=0
printf '%s' "$input" | "$REAL_SSH" "$@" || code=$?
if [[ -n "${AFTER_CALL:-}" && "$last" == "$AFTER_CALL"* ]]; then bash -c "$AFTER_HOOK"; fi
if [[ -n "${LOSE_ANSWER:-}" && "$last" == "$LOSE_ANSWER"* ]]; then exit 255; fi
exit "$code"
S
# With BSD_MV set, mv behaves like the macOS version: no --version and no -T.
real_mv="$(command -v mv)"
export REAL_MV="$real_mv"
cat > "$work/bin/mv" <<'S'
#!/bin/bash
# tf.sh asks for the version after its last check and before the rename.
if [[ -n "${GAP_HOOK:-}" && "$1" == --version &&
        -n "$(find "$HOME" -maxdepth 1 -name '.*_incoming.*')" ]]; then
    bash -c "$GAP_HOOK"
fi
if [[ -n "${BSD_MV:-}" && ( "$1" == --version || "$1" == -T ) ]]; then
    echo "mv: illegal option" >&2; exit 64
fi
exec "$REAL_MV" "$@"
S
chmod 700 "$work/bin/scp" "$work/bin/ssh" "$work/bin/mv"

make_local() {
    clear_all
    mkdir -p "$src/sub/deep" "$src/sub-2" "$src/empty" "$src/.hidden_dir"
    echo "one" > "$src/with space.txt"
    echo "hidden" > "$src/.hidden"
    echo "x" > "$src/.hidden_dir/x"
    echo "quote" > "$src/it's \$HOME \"q\" *.txt"
    echo "cz" > "$src/žluťoučký kůň.txt"
    : > "$src/zero"
    printf '#!/bin/sh\n' > "$src/sub/deep/run.sh"
    chmod 750 "$src/sub/deep/run.sh"
    head -c 200000 /dev/urandom > "$src/sub-2/data.bin"
}

run_tf() {
    status=0
    output="$(cd "$work/cwd" && env HOME="$test_home" \
        PATH="$work/bin:$PATH" "$@" 2>&1)" || status=$?
}

check() {
    local label ok=yes
    label="$(printf '%02d %s' "$((passed + failed + 1))" "$1")"
    shift
    while [[ $# -gt 0 ]]; do
        eval "$1" || { ok=no; echo "  condition failed: $1"; }
        shift
    done
    if [[ "$ok" == yes ]]; then
        passed=$((passed + 1))
        echo "PASS  $label"
    else
        failed=$((failed + 1))
        echo "FAIL  $label"
        echo "  exit code: $status"
        printf '%s\n' "$output" | sed 's/^/  | /'
    fi
}

exits() { [[ "$status" -eq "$1" ]]; }
says() { [[ "$output" == *"$1"* ]]; }
local_there() { [[ -e "$src" ]]; }
local_gone() { [[ ! -e "$src" ]]; }
remote_there() { remote "test -d ~/$name"; }
remote_gone() { remote "test ! -e ~/$name"; }
no_stage() {
    [[ -z "$(find "$test_home" -maxdepth 1 -name '.*_incoming.*')" ]] &&
        remote "cd && for p in ./.${name}_incoming.*; do [ ! -e \"\$p\" ] || exit 1; done"
}
snapshot() {
    (cd "$src" && find . -type f -exec cksum {} + | sort && find . -type d | sort)
}

echo "=== test_tf.sh version 1.2 ==="
echo "Computer: $(uname -s), $(hostname); Bash $BASH_VERSION; host: $host"
date "+%Y-%m-%d %H:%M:%S %z"
remote "true" || { echo "ERROR: cannot connect to $host without a password."; exit 1; }

make_local
before="$(snapshot)"
run_tf bash "$script" up "$host"
check "up: moved, source deleted" "exits 0" "says SUCCESS" local_gone remote_there no_stage
run_tf bash "$script" down "$host"
check "down: moved back, content and execute permission identical" "exits 0" \
    local_there remote_gone no_stage '[[ "$(snapshot)" == "$before" ]]' \
    '[[ -x "$src/sub/deep/run.sh" && ! -x "$src/zero" ]]'

make_local
remote "mkdir ~/$name && echo old > ~/$name/old"
run_tf bash "$script" up "$host"
check "up: destination exists, refused" "exits 1" "says 'already exists'" \
    local_there 'remote "test -f ~/$name/old"' no_stage
run_tf bash "$script" down "$host"
check "down: destination exists, refused" "exits 1" "says 'already exists'" \
    local_there remote_there

clear_all
run_tf bash "$script" up "$host"
check "up: no source directory" "exits 1" "says 'does not exist'" remote_gone
run_tf bash "$script" down "$host"
check "down: no source directory" "exits 1" "says 'does not exist'" local_gone

mkdir -p "$src/only_directory"
run_tf bash "$script" up "$host"
check "source without files, refused" "exits 1" "says 'contains no files'" \
    local_there remote_gone

make_local
ln -s /etc/hosts "$src/link"
run_tf bash "$script" up "$host"
check "link in the source, refused" "exits 1" "says 'links or special'" \
    local_there remote_gone

make_local
echo n > "$src/two"$'\n'"lines"
run_tf bash "$script" up "$host"
check "line break in a file name, refused" "exits 1" "says 'control characters'" \
    local_there remote_gone

make_local
status=0
output="$(cd "$src" && HOME="$test_home" \
    PATH="$work/bin:$PATH" bash "$script" up "$host" 2>&1)" || status=$?
check "run from inside the directory, refused" "exits 1" "says 'before running'" \
    local_there remote_gone

cp "$script" "$src/tf.sh"
run_tf bash "$src/tf.sh" up "$host"
check "script stored in the directory, refused" "exits 1" \
    "says 'must not be stored'" local_there remote_gone

make_local
run_tf bash "$script" up "no-such-host.invalid"
check "host cannot be reached" "exits 1" "says 'cannot connect'" local_there

run_tf env AFTER_SCP="exit 1" bash "$script" up "$host"
check "copying fails, incomplete copy removed" "exits 1" "says 'copying failed'" \
    "says 'Not moved'" local_there remote_gone no_stage

run_tf env AFTER_SCP="ssh -o BatchMode=yes $host 'echo bad > ~/.${name}_incoming.*/$name/zero'" \
    bash "$script" up "$host"
check "up: damaged copy detected" "exits 1" "says 'copy differs'" \
    local_there remote_gone no_stage

run_tf env AFTER_SCP="ssh -o BatchMode=yes $host 'chmod 600 ~/.${name}_incoming.*/$name/sub/deep/run.sh'" \
    bash "$script" up "$host"
check "lost execute permission detected" "exits 1" "says 'copy differs'" \
    local_there remote_gone no_stage

run_tf env AFTER_SCP="echo late > '$src/late.txt'" bash "$script" up "$host"
check "file added during the transfer detected" "exits 1" "says 'source changed'" \
    '[[ -f "$src/late.txt" ]]' remote_gone no_stage

make_local
run_tf env AFTER_CALL=side_publish \
    AFTER_HOOK="echo late > '$src/sub/late.txt'; echo changed > '$src/zero'" \
    bash "$script" up "$host"
check "files added or changed after verification are kept" "exits 3" \
    "says 'not deleted completely'" '[[ -f "$src/sub/late.txt" ]]' \
    '[[ "$(cat "$src/zero")" == changed ]]' '[[ ! -e "$src/.hidden" ]]' \
    remote_there no_stage

make_local
run_tf env FAIL_CALL=side_publish bash "$script" up "$host"
check "connection lost before the final name is set" "exits 1" "says UNCLEAR" \
    local_there remote_gone

make_local
run_tf bash "$script" up "$host"
run_tf env AFTER_SCP="echo bad > '$test_home'/.${name}_incoming.*/$name/zero" \
    bash "$script" down "$host"
check "down: damaged copy detected" "exits 1" "says 'copy differs'" \
    local_gone remote_there no_stage
run_tf env FAIL_CALL="TF_END" bash "$script" down "$host"
check "down: connection lost before deleting the source" "exits 3" \
    "says 'not deleted completely'" local_there remote_there no_stage

run_tf bash "$script" sideways "$host"
check "wrong direction" "exits 2" "says Usage"
run_tf bash "$script" up "-oProxyCommand=x"
check "invalid host name, refused" "exits 1" "says 'invalid host'"

make_local
run_tf env BEFORE_CALL=side_publish BEFORE_HOOK="ssh $host 'mkdir ~/$name && echo other > ~/$name/other' </dev/null" \
    bash "$script" up "$host"
check "up: destination appears just before the final name is set" "exits 1" "says UNCLEAR" \
    local_there 'remote "test -f ~/$name/other && test \$(ls -A ~/$name | wc -l) -eq 1"'

make_local
run_tf env BEFORE_CALL=side_publish BEFORE_HOOK="ssh $host 'mkdir ~/$name' </dev/null" \
    bash "$script" up "$host"
check "up: empty destination appears just before the final name is set" "exits 1" \
    "says 'already exists'" "says UNCLEAR" local_there \
    'remote "test -d ~/$name && test -z \"\$(ls -A ~/$name)\""'

for mv_type in "" bsd; do
    make_local
    run_tf bash "$script" up "$host"
    run_tf env BSD_MV="$mv_type" AFTER_CALL=side_manifest \
        AFTER_HOOK="mkdir -p '$src'; echo other > '$src/other'" bash "$script" down "$host"
    check "down: destination appears before the last check (mv: ${mv_type:-default})" "exits 1" \
        "says 'already exists'" remote_there '[[ "$(ls -A "$src")" == other ]]'

    make_local
    run_tf bash "$script" up "$host"
    run_tf env BSD_MV="$mv_type" GAP_HOOK="mkdir '$src'; echo other > '$src/other'" \
        bash "$script" down "$host"
    check "down: destination appears after the last check (mv: ${mv_type:-default})" "exits 1" \
        '! says "already exists"' "says UNCLEAR" remote_there '[[ "$(ls -A "$src")" == other ]]'
done

make_local
run_tf env AFTER_CALL=side_check_destination AFTER_HOOK="ln -s zero '$src/late_link'" \
    bash "$script" up "$host"
check "link added after the first source check" "exits 1" "says 'links or special'" \
    '[[ -L "$src/late_link" && -f "$src/.hidden" ]]' remote_gone no_stage

make_local
run_tf env AFTER_SCP="ln -s nowhere '$src/late_link'" bash "$script" up "$host"
check "broken link added during copying" "exits 1" "says 'links or special'" \
    '[[ -L "$src/late_link" && -f "$src/.hidden" ]]' remote_gone no_stage

make_local
run_tf env AFTER_SCP="ssh $host 'cd ~/.${name}_incoming.*/$name && ln -s zero late_link' </dev/null" \
    bash "$script" up "$host"
check "link added to the copy" "exits 1" "says 'links or special'" local_there remote_gone no_stage

make_local
run_tf env AFTER_SCP="touch '$src/back\\\\slash'" bash "$script" up "$host"
check "unsupported file name added during copying" "exits 1" "says 'control characters'" \
    '[[ -f "$src/.hidden" ]]' remote_gone no_stage

make_local
before="$(snapshot)"
run_tf bash "$script" up "$host"
run_tf env BSD_MV=1 bash "$script" down "$host"
check "down: moved with the macOS method" "exits 0" local_there remote_gone no_stage \
    '[[ "$(snapshot)" == "$before" ]]'

make_local
run_tf env AFTER_CALL=side_publish \
    AFTER_HOOK="mv '$src/sub-2' '$test_home/outside'; mkdir '$test_home/outside/empty'; ln -s '$test_home/outside' '$src/sub-2'" \
    bash "$script" up "$host"
check "directory replaced by a link: nothing outside is deleted" "exits 3" \
    '[[ -f "$test_home/outside/data.bin" && -d "$test_home/outside/empty" ]]' \
    '[[ -L "$src/sub-2" ]]' remote_there

make_local
run_tf env AFTER_CALL=side_publish \
    AFTER_HOOK="mv '$src' '$test_home/moved'; ln -s '$test_home/moved' '$src'" bash "$script" up "$host"
check "whole source replaced by a link: nothing deleted" "exits 3" "says 'was replaced'" \
    '[[ -f "$test_home/moved/zero" ]]' remote_there

make_local
run_tf env AFTER_CALL=side_publish \
    AFTER_HOOK="chmod 600 '$src/sub/deep/run.sh'; chmod 700 '$src/zero'" bash "$script" up "$host"
check "execute permission changed after verification: files kept" "exits 3" \
    '[[ -f "$src/sub/deep/run.sh" && -f "$src/zero" && ! -e "$src/.hidden" ]]' remote_there

make_local
run_tf env LOSE_ANSWER=side_publish bash "$script" up "$host"
check "connection lost after the final name was set" "exits 1" "says UNCLEAR" \
    local_there remote_there no_stage

make_local
run_tf env AFTER_CALL=side_publish AFTER_HOOK="ssh $host 'echo bad > ~/$name/zero' </dev/null" \
    bash "$script" up "$host"
check "final copy damaged: source kept" "exits 1" "says 'differs from the source'" \
    '[[ -f "$src/.hidden" && -f "$src/zero" ]]' remote_there

make_local
mkdir "$test_home/second"
cp -Rp "$src" "$test_home/second/$name"
first_code=0
second_code=0
(cd "$work/cwd" && HOME="$test_home" bash "$script" up "$host") > "$work/first" 2>&1 &
first_pid=$!
(cd "$work/cwd" && HOME="$test_home/second" bash "$script" up "$host") > "$work/second" 2>&1 || second_code=$?
wait "$first_pid" || first_code=$?
output="$(cat "$work/first" "$work/second")"
check "two simultaneous transfers: one succeeds, the other keeps its source" \
    '[[ "$first_code$second_code" == 01 || "$first_code$second_code" == 10 ]]' remote_there \
    '[[ "$first_code" -eq 0 || -f "$src/zero" ]]' \
    '[[ "$second_code" -eq 0 || -f "$test_home/second/$name/zero" ]]'

clear_all
mkdir -p "$test_home/arc/wrk"
echo 'echo "called: $*"' > "$test_home/arc/wrk/tf.sh"
aliases_call="export PROJECT_ROOT=/tmp ARC_TF_NAME=other; source '$wrk_dir/../aliases.sh'"
run_tf bash -c "$aliases_call; xtfup; xtfdown"
check "aliases call the script for ara" "exits 0" "says 'called: up ara'" "says 'called: down ara'"
run_tf bash -c "$aliases_call; xtfup extra"
check "alias usage error has the same exit code as the script" "exits 2" "says usage"

echo "=== Result: $passed passed, $failed failed ==="
[[ "$failed" -eq 0 ]]
