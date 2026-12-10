#!/bin/sh
# Headless tests of this config: every tests/test_*.vim runs in a fresh Vim (silent Ex mode) with the real vimrc.
# State, data and cache go to a temporary directory; the installed plugins are linked into it.
#
#   tests/run.sh                         all tests
#   tests/run.sh decode                  tests/test_decode.vim only
#   VIM_BIN=/usr/bin/vim tests/run.sh    with another Vim
set -u

tests_dir=$(cd "$(dirname "$0")" && pwd)
config_dir=$(dirname "$tests_dir")
vim_bin=${VIM_BIN:-vim}
data_dir=${XDG_DATA_HOME:-$HOME/.local/share}/vim
# the Java test starts jdtls and waits for the Maven import
timeout_seconds=240

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/vim-config-tests.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT

failed=0
for test_file in "$tests_dir"/test_${1:-*}.vim; do
    if [ ! -f "$test_file" ]; then
        echo "no such test: $test_file" >&2
        exit 2
    fi
    name=$(basename "$test_file" .vim)
    work_dir=$tmp_dir/$name
    mkdir -p "$work_dir/data/vim" "$work_dir/state" "$work_dir/cache" "$work_dir/cwd"
    for item in plugged vim-plug; do
        [ -e "$data_dir/$item" ] && ln -s "$data_dir/$item" "$work_dir/data/vim/$item"
    done

    (
        cd "$work_dir/cwd" || exit 1
        XDG_DATA_HOME=$work_dir/data XDG_STATE_HOME=$work_dir/state XDG_CACHE_HOME=$work_dir/cache \
            TEST_RESULT=$work_dir/result TEST_TMP=$work_dir \
            exec "$vim_bin" -N -u "$config_dir/vimrc" -es -S "$tests_dir/harness.vim" -S "$test_file" \
            </dev/null >"$work_dir/output" 2>&1
    ) &
    vim_pid=$!
    # The watchdog must not keep the output of this script open: its `sleep` would outlive the test and hold a
    # pipe (tests/run.sh | less) until the timeout.
    (
        sleep "$timeout_seconds"
        kill -9 "$vim_pid" 2>/dev/null
    ) >/dev/null 2>&1 </dev/null &
    watchdog_pid=$!
    wait "$vim_pid" 2>/dev/null
    pkill -P "$watchdog_pid" 2>/dev/null
    kill "$watchdog_pid" 2>/dev/null
    wait "$watchdog_pid" 2>/dev/null

    if [ -f "$work_dir/result" ] && [ "$(head -n 1 "$work_dir/result")" = ok ]; then
        printf 'ok    %s (%s checks)\n' "$name" "$(sed -n 2p "$work_dir/result")"
    else
        failed=1
        printf 'FAIL  %s\n' "$name"
        if [ -f "$work_dir/result" ]; then
            sed 's/^/      /' "$work_dir/result"
        else
            tail -n 20 "$work_dir/output" | sed 's/^/      /'
        fi
    fi
done
exit "$failed"