#!/bin/bash
# Test the pause file: while $DVDS/queue/transcode.pause is there, the transcoder starts no title.
# Run: bash tests/test-pause.sh   (TEST_KEEP=1 keeps the test folder)

source "$(dirname "${BASH_SOURCE[0]}")/test-guard.sh"
export TROGDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" TROGNAME=rip
source "$TROGDIR/rip-utils.sh"
source "$TROGDIR/dvd-utils.sh"
source "$TROGDIR/dvd-transcode.sh"
guard_check

# Never encode, and never run a new transcoder: record the title instead.
function transcode_title { echo "$3" >>"$T/encoded"; }
function write_report { :; }
function transcoder_files_ok { return 1; }

ok=0 bad=0
check() { guard_check; if eval "$2"; then echo "PASS $1"; ((ok++)); else echo "FAIL $1"; ((bad++)); fi; }

check "pause file in the queue folder" '[[ "$TRANSCODER_PAUSE_FILE" == "$DVDS/queue/transcode.pause" ]]'
mkdir -p "$DVDS/by-label/DVDID:ppp/log"   # the transcoder logs there
queue_edit add MEDIUM "DVDID:ppp"$'\t'"1"$'\t'"60"
queue_edit add MEDIUM "DVDID:ppp"$'\t'"2"$'\t'"70"

echo "## 1. Paused"
touch "$TRANSCODER_PAUSE_FILE"
( echo $$ >"$TRANSCODER_PID_FILE"; transcoder ) 2>"$T/log"   # $$: the pid the transcoder compares
check "no title encoded"         '[[ ! -e "$T/encoded" ]]'
check "queue kept"               '[[ $(wc -l <"$DVDS/queue/MEDIUM") -eq 2 ]]'
check "says why"                 'grep -q "paused" "$T/log"'
check "pid file removed"         '[[ ! -e "$TRANSCODER_PID_FILE" ]]'
check "status says paused"       'show_status 2>/dev/null | grep -q PAUSED'

echo "## 2. Not paused"
rm "$TRANSCODER_PAUSE_FILE"
( transcoder ) 2>"$T/log"
check "both titles encoded"      '[[ "$(paste -sd, "$T/encoded")" == 1,2 ]]'
check "queue empty"              '[[ ! -s "$DVDS/queue/MEDIUM" ]]'
check "status not paused"        '! show_status 2>/dev/null | grep -q PAUSED'

echo "## 3. Paused after a title"
queue_edit add MEDIUM "DVDID:ppp"$'\t'"3"$'\t'"80"
queue_edit add MEDIUM "DVDID:ppp"$'\t'"4"$'\t'"90"
function transcode_title { echo "$3" >>"$T/encoded"; touch "$TRANSCODER_PAUSE_FILE"; }
( transcoder ) 2>"$T/log"
check "stops after the one it is on" '[[ "$(paste -sd, "$T/encoded")" == 1,2,3 ]]'
check "the rest waits"           'grep -q "	4	" "$DVDS/queue/MEDIUM"'

echo
echo "$ok passed, $bad failed"
(( bad == 0 ))

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
