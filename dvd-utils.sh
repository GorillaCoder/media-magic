#!/bin/bash
#
# dvd-utils.sh: DVD settings, ids, status and report.md.
#
# Sources dvd-identify.sh, dvd-jellyfin.sh and dvd-damage.sh.
# A file that sources this one also gets the settings and functions of those files.
#
# An include file that only defines settings and functions, and is not itself executed.

#──────────────────────────────────( get ids )──────────────────────────────────

function get_dvd_id {
   # Given an output like the following: {{{
   #
   # Disc Title: PRIDE_AND_PREJUDICE
   # Title: 01, Length: 02:08:09.266 Chapters: 17, Cells: 18, Audio streams: 04, Subpictures: 03
   # Title: 02, Length: 00:03:57.000 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 00
   # Title: 03, Length: 00:06:03.333 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 03
   # Title: 04, Length: 00:08:04.500 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 03
   # Title: 05, Length: 00:06:17.934 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 03
   # Title: 06, Length: 00:13:08.700 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 03
   # Title: 07, Length: 00:00:24.000 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 00
   # Title: 08, Length: 00:00:14.000 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 00
   # Title: 09, Length: 00:00:10.233 Chapters: 02, Cells: 02, Audio streams: 01, Subpictures: 00
   # Longest track: 01
   #
   # This should be a portable solution, as it only depends on reading the length of every track in the DVD. Should we
   # switch off `lsdvd`, there are certainly other utilities that can provide title length to yield the same result.
   #
   # Lengths should be in HH:MM:SS format, stripping (not rounding) trailing miliseconds, with non-digit characters
   # removed. Example transformation:
   #     02:08:09.266  =>  020809
   #     00:03:57.000  =>  000357
   #     00:06:03.333  =>  000603
   #}}}

   declare -g dvd_info=$(lsdvd $DEVICE)

   dvd_title_lengths=$(
      awk '$1=="Title:" {
               sub(/\.[[:digit:]]{3}/, "")
               gsub(/:/, "")
               print $4
           }' <<< "$dvd_info"
   )

   declare -G LONGEST_TRACK=$(
      awk '/^Longest track:/ {print $3}' <<< "$dvd_info"
   )

   hashed=$( md5sum <<< "$dvd_title_lengths" )
   echo "${hashed%% *}"
}

#──────────────────────────────────( DVDs )────────────────────────────────────
# Track every id a DVD has, as is done for CDs. Ids are labelled IDTYPE:ID, as for
# CDs, even where only one type exists, so more types can be added later.
#
#   DVDID:  disc id, the CRC64 hash Windows uses. Names the main folder.
#   VOL:    volume label, up to 32 characters. NOT unique: discs can share one.
#   DVDMD5: libdvdread disc id (MD5 of the IFO files), as reported by lsdvd.
#   UUID:   filesystem UUID.
#   VSID:   volume set id.
#   POS:    point of sale code from the disc header. Usually empty.
#
# The volume number (2of4) is not an id. It only tells apart the names of discs in a set, as in by-vol/LABEL-2of4.
#
# ~/DVDs/by-label/DVDID:<id>/    the main copy
#     info/                      ids (vars.sh), tool output, report.md
#     log/                       logs
#     bin/                       dvdbackup mirror of the disc
#     HandBrake-<REZ>/           transcoded copies, one .mkv per movie or episode
# ~/DVDs/by-<idtype>/<id>        symlinks to the main copy, one folder per id type
#
# Before copying, 20 spots of the disc are read, and a badly damaged disc is refused (DVD_SKIP_CHECK=1 copies it
# anyway). Existing mounts are never trusted. A copy is deleted if the disc was swapped while it was being made.
# A copy is refused if a NAV pack in it is not at the block number it holds.
#
# dvdbackup must be the fixed build in ~/bin (~/repositories-3rd-party/dvdbackup, branch media-magic). Debian's 0.4.2-5
# writes blocks in the wrong place after a skip in VTS_nn_2.VOB and later, ends a file short, and can loop forever.
#
# dvdbackup skips a block it can not read, and leaves zeros in its place. Copy protection puts such blocks where no
# player goes, so a skipped area is damage only if libdvdnav plays it. A movie or episode more than 3% damaged
# (DVD_DAMAGE_MAIN), or another title more than 5% (DVD_DAMAGE_OTHER), is not transcoded. Insert a damaged disc again,
# cleaned, or another copy of it, and its damaged title sets are read again: the blocks read now replace the zeros, and
# the titles that change are transcoded again. The first copy skips ever more blocks past an area it can not read
# (dvdbackup -S), so a damaged disc takes hours, not days. Reading it again tries every block.
#
#     info/skipped.tsv           the areas dvdbackup skipped, and what plays them
#     info/damage.tsv            the damaged titles. Only there while there are any.
#
# --damaged lists the damaged discs and titles, and whether they are transcoded.
#
# ~/DVDs/queue/<REZ>             titles waiting to be transcoded, one file per REZ,
#                                one "label<TAB>title<TAB>seconds" line per title
#
# One transcode runs at a time, in the background. Before each one the queues are checked in order: MEDIUM first, then
# FULL, then LOW.
# A single transcoder does them, started when needed; its pid is in ~/DVDs/queue/transcoder.pid. It is dvd-transcode.sh,
# which after each title runs itself again with exec, so the newest code does the next one.
# While ~/DVDs/queue/transcode.pause is there, the transcoder stops after the title it is on, and starts no other.
# Delete it to continue: the next disc queued, or --transcode, starts the transcoder again.
# --status shows what is being copied, how far along it is, and the queue in order.
#
# Subtitles: FULL keeps every language, MEDIUM keeps English only, LOW has none.
# They are separate tracks, never burned in, default or forced. HandBrake misreads the times of some discs' picture
# subtitles, so ffmpeg always copies those from bin/ instead. Closed captions come from HandBrake.
#
# ~/DVDs/jellyfin/Movies/TITLE (YEAR)/TITLE (YEAR).mkv         symlinks to the FULL
#     extras/Title NN.mkv                                      copies, by its rules
#     TITLE (YEAR) - partN.mkv, extras/Extra N-NN.mkv          a movie on several discs
# ~/DVDs/jellyfin/Shows/TITLE (YEAR)/Season NN/TITLE SnnEnn NAME.mkv
# ~/DVDs/jellyfin-medium/                    the same, with links to the MEDIUM copies
#
# What a disc holds (a movie, several movies, or episodes) is found in this order.
# All of these are open data:
#   1. TheDiscDb, by DVDMD5. It can also say what each title is.
#   2. Wikidata and TVmaze, by the name in the volume label. The kind whose length
#      fits the titles wins. TVmaze also has the names of episodes.
#   3. The lengths of the titles alone.
# If these do not say which episodes it holds, the names TVmaze has are looked for in the menus of the disc
# (dvdunauthor, tesseract). If it holds several unknown movies, their names are looked for there too, but only suggested
# in report.md.
# A database that can not be reached is left out, and report.md says so. If none can be, the name in the volume label is
# used, marked as not sure.
# The result is in info/media.conf. To correct it use --choose, or edit it and run --jellyfin. --choose LABEL name
# movie|show "NAME (YEAR)" needs no database. Links are made by jellyfin_dvd; another player gets its own function like
# it.
#
# Every title is guessed to be a movie, episode, extra, audio-only or skip, from those, its length and the season in the
# volume label. Audio-only extras are recognised by a frozen picture. A title can also be chosen to be a trailer.
# Trailers and skipped titles are not transcoded.
# A chapter can be chosen as a title of its own, as 3.1 for chapter 1 of title 3, when one title holds several
# episodes. An episode can be given its number: --choose LABEL title 3.1 episode S01E14 "NAME". A chapter is transcoded
# from split/LABEL-t03c01.mkv, a copy of it with the streams unchanged, if there is one, otherwise from bin/. Its copies
# are named -t03c01.mkv.
#
#     info/known.tsv             what TheDiscDb says each title is, if anything
#     info/found.tsv             what Wikidata and TVmaze found for the name
#     info/menu.tsv              the text in the menus, if it was needed
#     info/unreachable           the databases the last lookup could not reach
#     info/guess.tsv             what rip.sh guessed, and why
#     info/choices.tsv           what the user chose instead. Never overwritten.
#     info/titles.tsv            the titles to transcode, made from those two
#     info/report.md             the decisions, the reasons, any problems, and the
#                                rip.sh --choose commands to decide otherwise
#
# Folders are named <transcoder>-<REZ> so other transcoders can be added later. Everything is mkv. Content is H.265; low
# quality resolutions are AV1.
#
#   FULL:   as high quality as possible. H.265, original audio (AC3 etc.) kept.
#   MEDIUM: a compromise: no size target. 10 bit H.265 at source resolution,
#           crf 28, preset medium, one pass. Letterbox bars cropped, primary
#           audio track only, AAC 128kbps.
#   LOW:    target 100MB for a 2 hour movie, for phones. AV1, --maxHeight 360,
#           48kbps Opus, 2 pass average bitrate (-b) instead of crf.
#
DVD_REZ="MEDIUM FULL LOW"   # HandBrake-<REZ> folders to create, most urgent first
DVD_MIN_SECONDS=900         # shorter titles are extras
# GNU dd. Reading with iflag=direct needs an aligned buffer, which the Rust dd that
# Ubuntu now installs as "dd" does not guarantee: it can fail on a DVD drive.
DD="$(command -v gnudd || echo dd)"
declare -A DVD_SUBTITLES=([FULL]=all [MEDIUM]=eng)   # languages to keep, per REZ
declare -A DVD_JELLYFIN=([jellyfin]=FULL [jellyfin-medium]=MEDIUM)   # folders of links, and the REZ each links to

source "$TROGDIR/dvd-identify.sh"
source "$TROGDIR/dvd-jellyfin.sh"
source "$TROGDIR/dvd-damage.sh"

# Print number $1 as $2 raw bytes, lowest byte first.
function little_endian {
    local i hex
    for ((i = 0; i < $2; i++)); do
        printf -v hex '\\x%02x' $(( ($1 >> (8 * i)) & 255 ))
        printf "$hex"
    done
}

# Print the CRC64 disc id (Windows IDvdInfo2::GetDiscID) of the DVD mounted at $1. File times are part of the hash, so
# only use it on a disc, not on a copy.
function get_dvd_crc64 {
    local dir="$1/VIDEO_TS" name ctime size byte i bit crc=-1
    local -a table
    [[ -r "$dir/VIDEO_TS.IFO" && -r "$dir/VTS_01_0.IFO" ]] || return 1
    for ((i = 0; i < 256; i++)); do
        crc=$i
        for bit in {1..8}; do
            # bash shifts are signed: mask off the copied sign bits.
            (( crc = crc & 1 ? (crc >> 1 & 0x7fffffffffffffff) ^ 0x92c64265d32139a4
                             :  crc >> 1 & 0x7fffffffffffffff ))
        done
        table[i]=$crc
    done
    crc=-1
    for byte in $(
        {
            find "$dir" -maxdepth 1 -type f -printf '%f\n' | LC_ALL=C sort | while IFS= read -r name; do
                read -r ctime size < <(stat -c '%Z %s' "$dir/$name")
                # Windows time: 100ns units since 1601.
                little_endian $(( (ctime + 11644473600) * 10000000 )) 8
                little_endian "$size" 4
                printf '%s\0' "$name"
            done
            head -c 65536 "$dir/VIDEO_TS.IFO"
            head -c 65536 "$dir/VTS_01_0.IFO"
        } | od -An -v -tu1
    ); do
        (( crc = (crc >> 8 & 0x00ffffffffffffff) ^ table[(crc & 255) ^ byte] ))
    done
    printf '%016x\n' "$crc"
}

# Print the POS (point of sale) code of the DVD at $1, if it has one: 8 bytes in the disc header, printed as text if
# possible, otherwise as hex.
function get_dvd_pos {
    local LC_ALL=C ifo="$1/VIDEO_TS/VIDEO_TS.IFO" hex text
    hex="$(od -An -v -tx1 -j 96 -N 8 "$ifo" | tr -d ' \n')"
    text="$(tail -c +97 "$ifo" | head -c 8 | tr -d '\0' | sed 's/^ *//; s/ *$//')"
    [[ "$hex" =~ ^(00|20|ff)*$ ]] && return
    if [[ "$text" =~ ^[[:graph:]]+$ ]]; then echo "$text"; else echo "$hex"; fi
}

# Print "2of4" for volume 2 of a 4 volume set, or nothing for a single disc. Good for telling the discs of a set apart
# by name. It is not an id.
function get_dvd_volume {
    local b1 b2 b3 b4 volumes volume
    read -r b1 b2 b3 b4 < <(od -An -v -tu1 -j 38 -N 4 "$1/VIDEO_TS/VIDEO_TS.IFO")
    volumes=$((b1 * 256 + b2)) volume=$((b3 * 256 + b4))
    (( volumes > 1 && volumes < 100 && volume >= 1 && volume <= volumes )) && echo "${volume}of${volumes}"
}

# Symlink $DVDS/by-<type>/<id> to the main copy. Ids such as volume labels are not unique, so if another disc already
# has the name, add _2, _3, ...
function link_dvd_id {
    local dir="$DVDS/by-$1" id="${2//\//_}" target="../by-label/$DVD_LABEL"
    [[ -z "$id" ]] && return
    mkdir -p "$dir"
    local name="$id" n=2
    while [[ -L "$dir/$name" || -e "$dir/$name" ]]; do
        [[ "$(readlink "$dir/$name")" == "$target" ]] && return
        name="${id}_$((n++))"
    done
    ln -s "$target" "$dir/$name"
}

# Select a ripped by-label folder: sets WORK_FOLDER, LOGDIR and its ids.
function load_dvd {
    WORK_FOLDER="$DVDS/by-label/$1"
    LOGDIR="$WORK_FOLDER/log"
    dvd_copied "$1" || { echo "$1: not fully ripped, skipping"; return 1; }
    unset ID_VOL DVD_VOLUME
    source "$WORK_FOLDER/info/vars.sh" || return 1
    [[ -f "$WORK_FOLDER/info/guess.tsv" ]] && return
    lookup_dvd || echo 1>&2 "Title lookup failed, guessing from the lengths for now"
    guess_titles
}

# Is the copy of a disc done? dvd_copied LABEL
# It also runs on the home server (sync.sh): it may use only DVDS and its arguments.
function dvd_copied {
    [[ -f "$DVDS/by-label/$1/bin/.done" ]]
}

# Is a disc being copied or transcoded now? dvd_busy LABEL dvdbackup and vobcopy write to its folder, HandBrake and
# ffmpeg read from it.
function dvd_busy {
    pgrep -f -- "^([^ ]*/)?(dvdbackup|vobcopy|HandBrakeCLI|ffmpeg) .*/by-label/$1(/| |\$)" >/dev/null
}

# Does a queue hold a title of the disc? dvd_queued LABEL
# It reads under the queue lock that queue_edit (dvd-transcode.sh) writes under.
function dvd_queued {
    local files=() rez
    # gawk stops at a file that is not there: give it only those that are.
    for rez in $DVD_REZ; do [[ -f "$DVDS/queue/$rez" ]] && files+=("$DVDS/queue/$rez"); done
    (( ${#files[@]} )) || return 1
    (
        flock -s 8 || exit 1
        gawk -v label="$1"$'\t' 'index($0, label) == 1 { found = 1; exit } END { exit !found }' "${files[@]}"
    ) 8>"$DVDS/queue/.lock"
}

# Print the links into a disc's folder, one "PATH<TAB>TARGET" line each, PATH from the top of DIR, sorted. They are in
# by-<idtype>/ and jellyfin*/.
# dvd_links LABEL [DIR]   DIR is $DVDS if not given. With LABEL "", every link into
# by-label. It also runs on the home server (sync.sh): it may use only its arguments.
function dvd_links {
    (
        cd "${2:-$DVDS}" || exit 1
        find . -mindepth 1 \( -path ./by-label -o -path ./queue -o -path './work-*' \) -prune \
            -o -type l -printf '%P\t%l\n' \
            | gawk -F'\t' -v label="$1" '
                label == "" ? $2 ~ /(^|\/)by-label\/[^\/]/ : index($2 "/", "/by-label/" label "/")' \
            | LC_ALL=C sort
    )
}

#─────────────────────────────────( status )───────────────────────────────────

# Print the name of a DVD: from media.conf, else the volume label, else LABEL. It also runs on the home server
# (sync.sh): it may use only DVDS and its arguments.
function dvd_name {
    (
        info="$DVDS/by-label/$1/info"
        unset ID_VOL TITLE YEAR
        source "$info/vars.sh"
        source "$info/media.conf"
        echo "${TITLE:-${ID_VOL:-$1}}${TITLE:+${YEAR:+ ($YEAR)}}"
    ) 2>/dev/null
}

# Print what is being copied, and the transcode queue in the order it will be done. Only reads, and never the disc
# itself: that would slow down the copy, or hang if the copy is stuck. The size of the disc comes from its mount (df).
function show_status {
    local args bin encoders i label line log mnt n=0 newest now out pid prog rest rez seconds size skipped title used
    echo "Copying:"
    for pid in $(pgrep -x 'vobcopy|dvdbackup'); do
        prog="$(cat "/proc/$pid/comm" 2>/dev/null)"
        mapfile -d '' -t args <"/proc/$pid/cmdline" || continue
        mnt= bin=
        for ((i = 0; i < ${#args[@]}; i++)); do
            case "${args[i]}" in
                --input-dir|-i)  mnt="${args[i+1]}" ;;
                --output-dir|-o) bin="${args[i+1]}" ;;
            esac
        done
        [[ "$bin" == "$DVDS/by-label/"*/bin || "$bin" == "$DVDS/by-label/"*/repair ]] || continue
        label="${bin%/*}" label="${label##*/}"
        # dvdbackup reads the device: its size is that of the mount.
        [[ -b "$mnt" ]] && mnt="$(findmnt -n -o TARGET "$mnt" | head -n 1)"
        size="$(df -B1 --output=used "$mnt" 2>/dev/null | tail -n 1)"
        # The space used, not the size: a hole in a file does not count.
        used="$(du -s -B1 "$bin" 2>/dev/null | cut -f 1)"
        newest="$(find "$bin" -type f -printf '%T@\n' 2>/dev/null | sort -n | tail -n 1)"
        newest="${newest:-$(date +%s)}"
        log="$(ls -t "${bin%/*}"/log/{dvdbackup,repair-*,vobcopy*}.log 2>/dev/null | head -n 1)"
        # The areas skipped so far, read as the damage check reads them.
        skipped="0 0"
        [[ "$prog" == dvdbackup && -n "$log" ]] \
            && skipped="$(dvdbackup_skipped "$log" "$bin/${label#DVDID:}/VIDEO_TS" running \
                | gawk '{ n++; b += $3 - $2 + 1 } END { print n + 0, b + 0 }')"
        gawk -v used="${used:-0}" -v size="${size:-0}" -v name="$(dvd_name "$label")" -v label="$label" \
             -v areas="${skipped% *}" -v blocks="${skipped#* }" -v prog="$prog" \
             -v repair="$([[ "$bin" == */repair ]] && echo 1)" -v idle="$(( $(date +%s) - ${newest%.*} ))" '
            END {
                part = size > 0 ? int(100 * used / size) : -1
                if (part > 99) part = 99    # it is still running
                if (repair) printf "  Repairing  %s  %s  (%.1f GB read)  %s\n", name, label, used / 1e9, prog
                else printf "  %4s  %s  %s  (%.1f of %.1f GB)  %s\n",
                    (part < 0 ? "?" : part "%"), name, label, used / 1e9, size / 1e9, prog
                if (areas) printf "        skipped %d area%s, %d blocks\n", areas, (areas > 1 ? "s" : ""), blocks
                if (idle >= 300) printf "        no progress for %d min\n", idle / 60
            }' </dev/null
        n=1
    done
    (( n )) || echo "  nothing"

    echo
    echo "Transcode queue, in order:"
    [[ -e "$TRANSCODER_PAUSE_FILE" ]] \
        && echo "  PAUSED after the title being transcoded now. To continue: rm $TRANSCODER_PAUSE_FILE"
    encoders="$(pgrep -af '^([^ ]*/)?(HandBrakeCLI|ffmpeg) ')"
    for rez in $DVD_REZ; do
        while IFS=$'\t' read -r label title seconds; do
            [[ -n "$label" ]] || continue
            out="$(transcoded_file "$rez" "$label" "$title")"
            line="$(printf '%-6s  %s, title %s  %s' "$rez" "$(dvd_name "$label")" "$title" "$label")"
            # What runs is not always first: a more urgent title may have been added.
            if grep -qF -- "${out%.mkv}.partial." <<<"$encoders"; then
                now+="$line  (now)"$'\n'
            else
                rest+="$line"$'\n'
            fi
        done < <(cat "$DVDS/queue/$rez" 2>/dev/null)
    done
    if [[ -z "$now$rest" ]]; then
        echo "  empty"
        return
    fi
    printf '%s' "$now$rest" | gawk '{ printf "  %3d. %s\n", NR, $0 }'
    # Old style transcoders (one per disc) only hold this lock.
    if ! transcoder_running \
        && { [[ ! -e "$DVDS/queue/.transcode.lock" ]] || flock -n "$DVDS/queue/.transcode.lock" true; }; then
        echo
        echo "Nothing is transcoding these. To start: $TROGDIR/$TROGNAME.sh --transcode"
    fi
}

# List every disc with damaged titles: per title its damage, its limit, and whether it is transcoded.
function damaged_dvds {
    local at damage done given label n=0 percent queued rez seconds state title type
    for damage in "$DVDS"/by-label/*/info/damage.tsv; do
        [[ -f "$damage" ]] || continue
        label="${damage%/info/damage.tsv}" label="${label##*/}"
        load_dvd "$label" >/dev/null || continue
        (( n++ )) && echo
        printf '%s  %s\n' "$(dvd_name "$label")" "$label"
        while IFS=$'\t' read -r title _ _ percent at seconds; do
            IFS=$'\t' read -r type given < <(dvd_titles | gawk -F'\t' -v t="$title" '$1 == t { print $3 "\t" $8 }')
            done=0 queued=0
            for rez in $DVD_REZ; do
                [[ -f "$(transcoded_file "$rez" "$label" "$title")" ]] && (( ++done ))
                grep -qsF "$label"$'\t'"$title"$'\t' "$DVDS/queue/$rez" && (( ++queued ))
            done
            if [[ "$type" == skip ]]; then state="skipped"
            elif too_damaged "$title" "$type"; then state="not transcoded (above the limit)"
            elif (( done == $(wc -w <<<"$DVD_REZ") )); then state="transcoded"
            elif (( queued )); then state="queued"
            else state="not transcoded"
            fi
            printf '  title %s, %s%s: %s%% damaged, about %s s near %d:%02d:%02d, limit %s%%: %s\n' \
                "$title" "$type" "$([[ "$given" != - ]] && echo " \"$given\"")" "$percent" "$seconds" \
                $((at / 3600)) $((at / 60 % 60)) $((at % 60)) "$(damage_limit "$type")" "$state"
        done <"$damage"
    done
    (( n )) || echo "No damaged discs."
}

#─────────────────────────────( report and choices )──────────────────────────

# Write info/report.md: what was decided about a disc and why, any problems, and the commands to decide otherwise.
function write_report {
    local at audio chapters conf down file folder given holds imdb kind label="$1" limit line link lost
    local me="$TROGDIR/$TROGNAME.sh --choose $1" minutes n=0 name near over percent problems ready report rez
    local seconds state subs title type what why year
    # These hide the ones rip.sh may have set: media.conf sets them for this disc.
    local DISCDB FIRST_EPISODE IMDB KIND PART SEASON TITLE WHY YEAR
    load_dvd "$label" >/dev/null || return 1
    conf="$WORK_FOLDER/info/media.conf"
    report="$WORK_FOLDER/info/report.md"
    [[ -f "$conf" ]] && source "$conf"
    media_ready && ready=1
    {
        printf '# %s\n\n' "${ID_VOL:-$label}${DVD_VOLUME:+, volume $DVD_VOLUME}"
        printf 'Written %s. Rewritten after every change, so do not edit it.\n\n' "$(date '+%F %T')"

        echo '## What it is'
        echo
        if [[ ! -f "$conf" ]]; then
            echo 'Not looked up yet. To do it now:'
            printf '\n    %s\n' "$TROGDIR/$TROGNAME.sh --jellyfin $label"
        else
            [[ "$KIND" == show ]] && PART=
            what="**${TITLE:-Unknown}${YEAR:+ ($YEAR)}**, a ${KIND}${PART:+, part $PART of a movie on several discs}"
            echo "$what${SEASON:+, season $SEASON}${FIRST_EPISODE:+, from episode $FIRST_EPISODE}."
            echo "Why: ${WHY:-found in Wikidata}."
            holds="$(dvd_titles | gawk -F'\t' '$3 == "movie" { m++ } $3 == "episode" { e++ }
                END {
                    if (m) printf("%d movie%s", m, (m > 1 ? "s" : ""))
                    if (m && e) printf(" and ")
                    if (e) printf("%d episode%s", e, (e > 1 ? "s" : ""))
                }')"
            echo "The disc holds ${holds:-no movies or episodes}."
            if grep -q '^#   ' "$conf"; then
                printf '\nWikidata and TVmaze found these. To use another one:\n\n'
                while IFS= read -r line; do
                    IFS=$'\x1f' read -r kind name year minutes imdb <<<"${line//$'\t'/$'\x1f'}"
                    printf '    %s match %d    # %s: %s (%s)%s\n' \
                        "$me" "$((++n))" "$kind" "$name" "${year:-?}" "${minutes:+, $minutes min}"
                done < <(sed -n 's/^#   //p' "$conf")
            fi
            if [[ -s "$WORK_FOLDER/info/menu-movies.tsv" && -z "$DISCDB" ]]; then
                printf '\nThe menu of the disc suggests these movies. To use them:\n\n'
                while IFS=$'\t' read -r title name; do
                    printf '    %s title %s movie "%s"\n' "$me" "$title" "$name"
                done <"$WORK_FOLDER/info/menu-movies.tsv"
            fi
            echo
            echo "To look the disc up again, search for another name, name it yourself, or set the details of a show:"
            echo
            printf '    %s search\n    %s search "NAME"\n' "$me" "$me"
            printf '    %s name movie "NAME (YEAR)"\n    %s name show "NAME (YEAR)"\n' "$me" "$me"
            printf '    %s season 1\n    %s first-episode 1\n' "$me" "$me"
            printf '\nIf the movie is on several discs, set the part this disc holds (0: the whole movie):\n\n'
            printf '    %s part 2\n' "$me"
        fi

        printf '\n## Titles\n\n'
        echo 'A title can be a movie, episode, extra, audio-only, trailer or skip. Extras and'
        printf 'trailers can have a name, and so can each movie on a disc with several:\n\n'
        printf '    %s title 2 extra "Making of"\n    %s title 2 movie "NAME (YEAR)"\n' "$me" "$me"
        printf '\nA chapter is a title of its own, as 3.1 for chapter 1 of title 3, and an episode can be given its\n'
        printf 'number:\n\n    %s title 3.1 episode S01E14 "NAME"\n' "$me"
        while IFS=$'\t' read -r title seconds type why chapters audio subs given; do
            printf '\n### Title %s: %s%s\n\n' "$title" "$type" "$([[ "$given" != - ]] && echo ", \"$given\"")"
            echo "- Why: $why"
            printf -- '- Length %d:%02d:%02d, chapters: %s, audio: %s, subtitles: %s\n' \
                $((${seconds%.*} / 3600)) $((${seconds%.*} / 60 % 60)) $((${seconds%.*} % 60)) \
                "$chapters" "$audio" "$subs"
            over=
            # A chapter, as 3.1, has the damage of its title.
            if read -r percent at lost < <(title_damage "${title%%.*}"); then
                limit="$(damage_limit "$type")"
                near="$(printf '%d:%02d:%02d' $((at / 3600)) $((at / 60 % 60)) $((at % 60)))"
                echo "- Damaged: $percent%, about $lost s near $near. The limit is $limit%."
                if [[ "$type" == skip ]]; then
                    :
                elif too_damaged "${title%%.*}" "$type"; then
                    over=1
                    problems+="- Title $title is $percent% damaged, more than the limit of $limit%, so it is not"
                    problems+=" transcoded. Clean the disc, or find another copy of it, and insert it:"
                    problems+=" the damaged areas are read again."$'\n'
                else
                    problems+="- Title $title is $percent% damaged, about $lost s near $near. It is transcoded anyway."
                    problems+=" To repair it, clean the disc, or find another copy of it, and insert it."$'\n'
                fi
            fi
            if [[ "$type" == skip ]]; then
                printf '\n    %s title %s extra\n    %s title %s trailer\n' "$me" "$title" "$me" "$title"
                continue
            fi
            for rez in $DVD_REZ; do
                file="$(transcoded_file "$rez" "$label" "$title")"
                if [[ -f "$file" ]]; then
                    state="$(stat -Lc %s "$file" | numfmt --to=si)B"
                elif grep -qsF "$label"$'\t'"$title"$'\t' "$DVDS/queue/$rez"; then
                    state="waiting or being transcoded"
                elif [[ -n "$over" ]]; then
                    state="not transcoded, too damaged"
                else
                    state="missing"
                    problems+="- Title $title has no $rez copy. If it failed, log/handbrake.log says why. To try again:"
                    problems+=$'\n\n'"    $TROGDIR/$TROGNAME.sh --transcode $label"$'\n\n'
                fi
                echo "- $rez: $state"
                folder="$(jellyfin_folders "$rez")"
                link="$([[ -n "$folder" ]] \
                    && find "$folder" -type l -lname "*/by-label/$label/HandBrake-$rez/${file##*/}" \
                        -printf '%P' -quit 2>/dev/null)"
                [[ -n "$link" ]] && echo "- Jellyfin: ${folder##*/}/$link"
                if [[ "$rez" == FULL && "$link" == Movies/*/extras/Movie\ * ]]; then
                    problems+="- Title $title may be another movie. To name it:"$'\n\n'
                    problems+="    $me title $title movie \"NAME (YEAR)\""$'\n\n'
                fi
                if [[ -f "$file" && -f "$WORK_FOLDER/info/bad-subtitles-$rez-$title" ]]; then
                    problems+="- Subtitles may be wrong in the $rez copy of title $title, see log/subtitles.log."
                    problems+=" To transcode it again:"$'\n\n'
                    problems+="    rm '$file'; $TROGDIR/$TROGNAME.sh --transcode $label"$'\n\n'
                fi
                if [[ -n "$ready" && -n "$folder" && -f "$file" && -z "$link" ]]; then
                    problems+="- Title $title is not in the ${folder##*/} folder."
                    problems+=" Another disc may already have its name. Fix that, then:"$'\n\n'
                    problems+="    $TROGDIR/$TROGNAME.sh --jellyfin $label"$'\n\n'
                fi
            done
            printf '\n    %s title %s skip\n' "$me" "$title"
            [[ "$type" == extra || "$type" == audio-only ]] || printf '    %s title %s extra\n' "$me" "$title"
            [[ "$type" == movie   ]] || printf '    %s title %s movie\n'   "$me" "$title"
            [[ "$type" == episode ]] || printf '    %s title %s episode\n' "$me" "$title"
        done < <(dvd_titles)

        if [[ -f "$WORK_FOLDER/info/skipped.tsv" ]]; then
            printf '\n## Copy\n\n'
            gawk -F'\t' '{ n = $3 - $2 + 1; all += n; areas++
                    if ($4 == "-") none += n; else if ($4 == "menu") menu += n; else titles += n }
                END {
                    printf "Some blocks could not be read: %d area%s, %d blocks (%.1f MB).",
                        areas, (areas > 1 ? "s" : ""), all, all * 2048 / 1e6
                    print " They are zeros in the copy."
                    if (none)   printf "- %d blocks are where no title plays, probably copy protection.\n", none
                    if (menu)   printf "- %d blocks are in the menus.\n", menu
                    if (titles) printf "- %d blocks are in titles, see the titles above.\n", titles
                }' "$WORK_FOLDER/info/skipped.tsv"
        fi

        down="$(paste -sd, "$WORK_FOLDER/info/unreachable" 2>/dev/null | sed 's/,/, /g')"
        [[ -f "$WORK_FOLDER/info/known.tsv" || "$WHY" == "chosen by you" || "$down" == *TheDiscDb* ]] \
            || problems="- Not looked up by its id in TheDiscDb yet. To do that: $me search"$'\n'"$problems"
        if [[ -n "$down" && "$WHY" != "chosen by you" ]]; then
            line="- The last lookup could not reach $down, so it may be incomplete. To try again:"$'\n\n'
            problems="$line    $me search"$'\n\n'"$problems"
        fi
        [[ -f "$conf" ]] \
            && grep -q '^# NOT SURE' "$conf" \
            && problems="- Not sure what this disc is. Please check it under \"What it is\"."$'\n'"$problems"
        [[ -z "$TITLE" ]] && problems="- The title is unknown. See \"What it is\"."$'\n'"$problems"
        [[ "$KIND" == show && ( -z "$SEASON" || -z "$FIRST_EPISODE" ) ]] \
            && problems="- The season or first episode is unknown. Set it under \"What it is\"."$'\n'"$problems"
        printf '\n## Problems\n\n%s\n' "${problems:-None.}"
    } >"$report.$$" && mv "$report.$$" "$report"
}

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
