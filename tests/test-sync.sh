#!/bin/bash
# Test sync.sh with a fake ripping box and a fake server, both in a test folder.
# Run: bash tests/test-sync.sh   (TEST_KEEP=1 keeps the test folder)

source "$(dirname "${BASH_SOURCE[0]}")/test-guard.sh"
export DVD_UPLOAD="$T/server/DVDs"
mkdir -p "$DVD_UPLOAD"
source "$(dirname "${BASH_SOURCE[0]}")/../sync.sh"
guard_check
S="$DVD_UPLOAD"

ok=0 bad=0
check() { guard_check; if eval "$2"; then echo "PASS $1"; ((ok++)); else echo "FAIL $1"; ((bad++)); fi; }

disc() {  # disc LABEL MOVIE   A fake copied disc, with its links.
    local d="$DVDS/by-label/$1" j
    mkdir -p "$d"/{bin,info,log,HandBrake-FULL,HandBrake-MEDIUM} "$DVDS/by-vol"
    touch "$d/bin/.done"; head -c 300000 /dev/urandom >"$d/bin/VTS_01_1.VOB"
    printf 'export ID_VOL=%s\nexport ID_DVDMD5=md5-%s\n' "${2// /_}" "$1" >"$d/info/vars.sh"
    printf "TITLE='%s'\n" "${2% (*}" >"$d/info/media.conf"
    printf '1\t60\n' >"$d/info/titles.tsv"
    echo full >"$d/HandBrake-FULL/$1-t01.mkv"; echo med >"$d/HandBrake-MEDIUM/$1-t01.mkv"
    ln -s "../by-label/$1" "$DVDS/by-vol/${2// /_}"
    for j in jellyfin:FULL jellyfin-medium:MEDIUM; do
        mkdir -p "$DVDS/${j%:*}/Movies/$2"
        ln -sr "$d/HandBrake-${j#*:}/$1-t01.mkv" "$DVDS/${j%:*}/Movies/$2/$2.mkv"
    done
}

# Paths used in several steps, from the top of a DVD folder.
A_FULL="by-label/DVDID:aaa/HandBrake-FULL/DVDID:aaa-t01.mkv"
A_MEDIUM="by-label/DVDID:aaa/HandBrake-MEDIUM/DVDID:aaa-t01.mkv"
B_FULL1="by-label/DVDID:bbb/HandBrake-FULL/DVDID:bbb-t01.mkv"
B_FULL2="by-label/DVDID:bbb/HandBrake-FULL/DVDID:bbb-t02.mkv"
A_LINK="jellyfin/Movies/Movie A (2001)/Movie A (2001).mkv"
A2_LINK="jellyfin/Movies/Movie A2 (2001)/Movie A2 (2001).mkv"
B_LINK="jellyfin/Movies/Movie B (2002)/Movie B (2002).mkv"
GONE="jellyfin-medium/Movies/Gone (2000)/Gone (2000)"

echo "## 1. First upload of two discs"
disc DVDID:aaa "Movie A (2001)"; disc DVDID:bbb "Movie B (2002)"
upload_dvds 0 >/dev/null 2>&1
check "disc A uploaded"        '[[ -f "$S/by-label/DVDID:aaa/bin/VTS_01_1.VOB" ]]'
check "links work on server"   '[[ "$(cat "$S/$A_LINK")" == full ]]'
check "by-vol link"            '[[ -L "$S/by-vol/Movie_A_(2001)" ]]'
check "queue not uploaded"     '[[ ! -e "$S/queue" ]]'

echo "## 2. Nothing changed: nothing is sent again"
out="$(upload_dvds 0 DVDID:aaa 2>&1)"
check "no file sent"           '! grep -q "VTS_01_1.VOB\|t01.mkv" <<<"$out"'

echo "## 3. A file changes, a file is deleted, the movie is renamed"
echo full2 >"$DVDS/$A_FULL"
rm "$DVDS/$A_MEDIUM"
rm -r "$DVDS/jellyfin/Movies/Movie A (2001)" "$DVDS/jellyfin-medium/Movies/Movie A (2001)"
mkdir -p "$(dirname "$DVDS/$A2_LINK")"
ln -sr "$DVDS/$A_FULL" "$DVDS/$A2_LINK"
echo jf >"$S/${A_LINK%.mkv}.nfo"
upload_dvds 0 DVDID:aaa >/dev/null 2>&1
check "changed file sent"      '[[ "$(cat "$S/$A_FULL")" == full2 ]]'
check "deleted file deleted"   '[[ ! -e "$S/$A_MEDIUM" ]]'
check "old link removed"       '[[ ! -L "$S/$A_LINK" ]]'
check "Jellyfin .nfo kept"     '[[ -f "$S/${A_LINK%.mkv}.nfo" ]]'
check "empty folder removed"   '[[ ! -d "$S/jellyfin-medium/Movies/Movie A (2001)" ]]'
check "new link made"          '[[ -L "$S/$A2_LINK" ]]'
check "disc B untouched"       '[[ -L "$S/$B_LINK" ]]'

echo "## 4. Remove after upload: B has a title queued, A has none"
printf 'DVDID:bbb\t2\t60\n' >"$DVDS/queue/LOW"
upload_dvds 1
check "A removed from ripping box"     '[[ ! -e "$DVDS/by-label/DVDID:aaa" && ! -L "$DVDS/$A2_LINK" ]]'
check "A kept on server"               '[[ -f "$S/by-label/DVDID:aaa/bin/VTS_01_1.VOB" && -L "$S/$A2_LINK" ]]'
check "B kept on ripping box (queued)" '[[ -d "$DVDS/by-label/DVDID:bbb" ]]'

echo "## 5. Another disc C, copied later, wants a link path A has on the server"
disc DVDID:ccc "Movie A2 (2001)" 2>/dev/null
upload_dvds 0 DVDID:ccc
check "A's link not taken"     '[[ "$(readlink "$S/$A2_LINK")" == *DVDID:aaa* ]]'

echo "## 6. A damaged disc is kept on the ripping box"
: >"$DVDS/queue/LOW"; printf '1\n' >"$DVDS/by-label/DVDID:bbb/info/damage.tsv"
upload_dvds 1 DVDID:bbb
check "damaged B kept"         '[[ -d "$DVDS/by-label/DVDID:bbb" ]]'

echo "## 7. A copy that is not done is not uploaded"
mkdir -p "$DVDS/by-label/DVDID:ddd/bin"
upload_dvds 0 DVDID:ddd
check "D not on server"        '[[ ! -e "$S/by-label/DVDID:ddd" ]]'

echo "## 8. An old link on the server from before, and a link with a new target"
mkdir -p "$S/jellyfin/Movies/Old Name"
ln -s "../../../$B_FULL1" "$S/jellyfin/Movies/Old Name/Old Name.mkv"
echo t2 >"$DVDS/$B_FULL2"; rm -f "$DVDS/by-label/DVDID:bbb/info/damage.tsv"
ln -sfr "$DVDS/$B_FULL2" "$DVDS/$B_LINK"
upload_dvds 0 DVDID:bbb
check "old link removed"       '[[ ! -e "$S/jellyfin/Movies/Old Name" ]]'
check "new target uploaded"    '[[ "$(cat "$S/$B_LINK")" == t2 ]]'

echo "## 9. The report is a bash script that finds the issues, and fixes them"
mkdir -p "$S/work-123" "$S/by-label/DVDID:eee/bin"
for x in fff ggg; do
    mkdir -p "$S/by-label/DVDID:$x/bin" "$S/by-label/DVDID:$x/info"
    touch "$S/by-label/DVDID:$x/bin/.done"
    printf 'export ID_VOL=Same_Vol\nexport ID_DVDMD5=m-%s\n' $x >"$S/by-label/DVDID:$x/info/vars.sh"
    printf "TITLE='Same'\nYEAR=1959\n" >"$S/by-label/DVDID:$x/info/media.conf"
done
ln -s "../../../by-label/DVDID:zzz/x.mkv" "$S/jellyfin/Movies/broken.mkv"
mkdir -p "$S/$GONE.trickplay"; echo nfo >"$S/$GONE.nfo"
echo nfo >"$S/${B_LINK%.mkv}.nfo"
report_issues >"$T/fix.sh"
check "names orphan trickplay"   'grep -qF "'\''$GONE.trickplay'\''" "$T/fix.sh"'
check "names orphan .nfo"        'grep -qF "'\''$GONE.nfo'\''" "$T/fix.sh"'
check "keeps a used .nfo"        '! grep -q "Movie B (2002).nfo" "$T/fix.sh"'
check "report is valid bash"     'bash -n "$T/fix.sh"'
check "names unfinished copy"    'grep -q "A copy that is not done: DVDID:eee" "$T/fix.sh"'
check "names same name+vol"      'grep -q "One name and one volume label on several discs: Same (1959)" "$T/fix.sh"'
check "names ripping box folder" 'grep -q "rm -rf -- .work-123." "$T/fix.sh"'
check "names broken link"        'grep -q "rm -f -- .jellyfin/Movies/broken.mkv." "$T/fix.sh"'
bash "$T/fix.sh" >/dev/null 2>&1
check "fix removed eee"          '[[ ! -e "$S/by-label/DVDID:eee" ]]'
check "fix removed work-123"     '[[ ! -e "$S/work-123" ]]'
check "fix removed broken"       '[[ ! -L "$S/jellyfin/Movies/broken.mkv" ]]'
check "fix kept fff and ggg"     '[[ -d "$S/by-label/DVDID:fff" && -d "$S/by-label/DVDID:ggg" ]]'

echo; echo "passed $ok, failed $bad"
(( bad == 0 ))

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
