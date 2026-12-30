#!/bin/bash
#
# test-guard.sh: source this first in every test, before any code of media-magic.
# It keeps a test away from the real ~/DVDs, ~/CDs, the config and the server:
#
#   - HOME is a new folder under TEST_ROOT, so ~/DVDs, ~/CDs and the config file
#     are fake, and there is no ~/.ssh to reach the server with.
#   - guard_check stops the test if a path points out of that folder, or if the
#     folder is larger than TEST_MAX_MB. Call it after sourcing the code, and
#     after each step.
#
# TEST_ROOT must not be a tmpfs: a tmpfs is memory, and a test that goes wrong may fill it until the OOM killer stops
# some program(s).

TEST_ROOT="${TEST_ROOT:-/tmp/claude/media-magic/test}"
TEST_MAX_MB="${TEST_MAX_MB:-100}"

function guard_stop { echo "TEST STOPPED: $*" >&2; exit 99; }

mkdir -p "$TEST_ROOT" || guard_stop "can not make $TEST_ROOT"
[[ "$(findmnt -n -o FSTYPE -T "$TEST_ROOT")" != tmpfs ]] || guard_stop "$TEST_ROOT is a tmpfs"
T="$(mktemp -d "$TEST_ROOT/test.XXXXXX")" || guard_stop "can not make a test folder"

export HOME="$T/home" DVDS="$T/home/DVDs" CDS="$T/home/CDs" CONFIG_FILE="$T/home/.config/media-magic/config"
mkdir -p "$DVDS/queue" "$CDS"
unset DVD_UPLOAD DVD_UPLOAD_SSH

# guard_check   Stop the test if a setting points out of $T, or $T is too large.
function guard_check {
    local size v
    for v in HOME DVDS CDS CONFIG_FILE DVD_UPLOAD; do
        [[ -z "${!v}" || "${!v}" == "$T"/* ]] || guard_stop "$v is ${!v}, not in $T"
    done
    size="$(du -sm "$T" | cut -f1)"
    (( size <= TEST_MAX_MB )) || guard_stop "$T has $size MB, more than $TEST_MAX_MB MB"
}

# The test removes its folder when it ends, unless TEST_KEEP=1.
trap '[[ "${TEST_KEEP:-}" == 1 ]] || rm -rf -- "$T"' EXIT

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
