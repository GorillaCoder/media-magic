#!/bin/bash
# Test titles made of one chapter of a title (3.1): --choose, the queue, the file names, the encoder input, the links.
# Run: bash tests/test-chapters.sh   (TEST_KEEP=1 keeps the test folder)

source "$(dirname "${BASH_SOURCE[0]}")/test-guard.sh"
export TROGDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" TROGNAME=rip
source "$TROGDIR/rip-utils.sh"
source "$TROGDIR/dvd-utils.sh"
source "$TROGDIR/dvd-transcode.sh"
guard_check

# Never start an encoder: record what would be encoded instead.
function transcode_missing { :; }
function HandBrakeCLI { echo "$*" >>"$T/handbrake.args"; }
function nice { shift 2; "$@"; }
function check_length { :; }

ok=0 bad=0
check() { guard_check; if eval "$2"; then echo "PASS $1"; ((ok++)); else echo "FAIL $1"; ((bad++)); fi; }

L=DVDID:ccc
D="$DVDS/by-label/$L"
mkdir -p "$D"/{bin/ccc,info,log,split}
touch "$D/bin/.done"
printf 'export ID_VOL=SHOW_TV\nexport DVD_ID=ccc\n' >"$D/info/vars.sh"
printf '1\t60.5\textra\tshort\t1\ten\t-\n3\t300.5\tmovie\tlongest\t2\ten\t-\n' >"$D/info/guess.tsv"
cat >"$D/info/titles.json" <<'EOF'
{ "track": [ { "ix": 1, "length": 60.5, "chapter": [ { "ix": 1, "length": 60.5 } ] },
             { "ix": 3, "length": 300.5,
               "chapter": [ { "ix": 1, "length": 100.25 }, { "ix": 2, "length": 200.25 } ] } ] }
EOF
touch "$D/info/choices.tsv"

echo "## 1. File names"
check "title tag of a title"     '[[ "$(title_tag 3) $(title_tag 08)" == "t03 t08" ]]'
check "title tag of a chapter"   '[[ "$(title_tag 3.1)" == t03c01 ]]'
check "transcoded chapter"       '[[ "$(transcoded_file FULL "$L" 3.2)" == "$D/HandBrake-FULL/$L-t03c02.mkv" ]]'
check "split chapter"            '[[ "$(split_file "$L" 3.1)" == "$D/split/$L-t03c01.mkv" ]]'

echo "## 2. --choose"
choose_dvd "$L" name show "Show (1953)" >/dev/null
choose_dvd "$L" title 3 skip >/dev/null
choose_dvd "$L" title 3.1 episode S01E14 "First One" >/dev/null
choose_dvd "$L" title 3.2 episode S02E07 "Second: One" >/dev/null
check "chapter choice has its length" 'grep -qxF "3.1	episode	S01E14 First One	100.25" "$D/info/choices.tsv"'
check "name is cleaned"          'grep -qF "S02E07 Second One" "$D/info/choices.tsv"'
check "no such chapter"          '! choose_dvd "$L" title 3.9 episode >/dev/null'
check "chapters follow title 3"  '[[ "$(dvd_titles | cut -f1 | paste -sd,)" == 1,3,3.1,3.2 ]]'
check "titles.tsv"               '[[ "$(paste -sd, "$D/info/titles.tsv")" == "1	60.5,3.1	100.25,3.2	200.25" ]]'

echo "## 3. Queue"
queue_dvd "$L"
check "queued"                   'grep -qxF "$L	3.1	100.25" "$DVDS/queue/FULL"'
check "skipped title not queued" '! grep -qF "$L	3	" "$DVDS/queue/FULL"'

echo "## 4. Encoder input"
load_dvd "$L" >/dev/null
: >"$T/handbrake.args"
handbrake 3.2 200.25 "$T/out.mkv"
check "chapter from the disc"    'grep -q -- "-i $D/bin/ccc -t 3 -c 2 " "$T/handbrake.args"'
touch "$(split_file "$L" 3.1)"
: >"$T/handbrake.args"
handbrake 3.1 100.25 "$T/out.mkv"
check "chapter from split file"  'grep -q -- "^-i $D/split/$L-t03c01.mkv -f av_mkv" "$T/handbrake.args"'
check "split file: one try"      '[[ $(wc -l <"$T/handbrake.args") -eq 1 ]]'
: >"$T/handbrake.args"
handbrake 1 60.5 "$T/out.mkv"
check "whole title"              'grep -q -- "-i $D/bin/ccc -t 1 -f" "$T/handbrake.args"'

echo "## 5. Jellyfin links"
for rez in FULL MEDIUM; do
    mkdir -p "$D/HandBrake-$rez"
    for t in 1 3.1 3.2; do echo x >"$(transcoded_file "$rez" "$L" "$t")"; done
done
jellyfin_dvd "$L" >/dev/null
S="$DVDS/jellyfin/Shows/Show (1953)"
check "episode by its number"    '[[ -L "$S/Season 01/Show S01E14 First One.mkv" ]]'
check "another season"           '[[ -L "$S/Season 02/Show S02E07 Second One.mkv" ]]'
E1="$S/Season 01/Show S01E14 First One.mkv"
check "links the chapter"        '[[ "$(readlink -f "$E1")" == "$D/HandBrake-FULL/$L-t03c01.mkv" ]]'
M="$DVDS/jellyfin-medium/Shows/Show (1953)"
check "medium too"               '[[ -L "$M/Season 02/Show S02E07 Second One.mkv" ]]'
check "show extra, no season"    '[[ -L "$S/extras/Extra 01.mkv" ]]'
write_report "$L"
check "report lists 3.1"         'grep -q "^### Title 3.1: episode" "$D/info/report.md"'

echo "## 6. An unnumbered chapter extra"
choose_dvd "$L" title 3.2 extra >/dev/null
jellyfin_dvd "$L" >/dev/null
check "extra named by chapter"   '[[ -L "$S/extras/Extra 03.2.mkv" ]]'
check "old episode link gone"    '[[ ! -e "$S/Season 02/Show S02E07 Second One.mkv" ]]'

echo
echo "$ok passed, $bad failed"
(( bad == 0 ))

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
