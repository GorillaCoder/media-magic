#!/bin/bash
#
# dvd-transcode.sh: queue DVDs, and transcode them in the background.
# Iterates by calling itself via exec (functional in spirit), so any change to the code is used.
# Source it to define its settings and functions, or run it to transcode.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # Started by rip.sh, which exports these, so report.md names rip.sh.
    export TROGDIR="${TROGDIR:-$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd )}"
    export TROGNAME="${TROGNAME:-rip}"
    source "$TROGDIR/rip-utils.sh"
    source "$TROGDIR/dvd-utils.sh"
fi

# check_length FILE SECONDS   Is the video about as long as it should be?
# Measures the video stream, not the file: a subtitle can run on past the end.
function check_length {
    local got="$(ffprobe -v error -select_streams v:0 -show_entries stream=duration:stream_tags=DURATION \
        -of default=nw=1:nk=1 "$1" | gawk -F: '$1 != "N/A" { print NF == 3 ? $1 * 3600 + $2 * 60 + $3 : $1; exit }')"
    gawk -v a="$got" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(a > 0 && d <= 5 + b * .02) }' \
        || { echo "$1 is ${got:-0}s long, expected ${2}s"; return 1; }
}

# add_subtitles FILE TITLE SECONDS LANGUAGE|all
# Replace the picture subtitles in an encoded FILE with the ones on the disc. HandBrake gets the times of some wrong
# ("invalid PTS" in its log).
function add_subtitles {
    local file="$1" title="$2" seconds="$3" lang="$4" new="${1%.mkv}.subs.mkv" index codec disc
    local chapter=() maps=(-map 0:v -map 0:a)
    # A chapter, as 3.1: only that chapter of the title. -preindex finds where it starts exactly.
    [[ "$title" == *.* ]] && chapter=(-chapter_start "${title#*.}" -chapter_end "${title#*.}" -preindex 1)
    # Keep other kinds, i.e. closed captions, from HandBrake.
    while IFS=, read -r index codec; do
        [[ "$codec" == dvd_subtitle ]] || maps+=(-map "0:$index")
    done < <(ffprobe -v error -select_streams s -show_entries stream=index,codec_name -of csv=p=0 "$file")
    # The wanted subtitles on the disc, by language.
    disc="$(ffprobe -v error -f dvdvideo -title "${title%%.*}" "${chapter[@]}" -select_streams s \
        -show_entries stream=index:stream_tags=language -of csv=p=0 \
        "$WORK_FOLDER/bin/$DVD_ID" 2>>"$LOGDIR/subtitles.log")" || return 1
    while IFS=, read -r index codec; do
        [[ -n "$index" && ( "$lang" == all || "$codec" == "$lang" ) ]] && maps+=(-map "1:$index")
    done <<<"$disc"

    if nice -n 10 ffmpeg -nostdin -v error -y -i "$file" \
            -f dvdvideo -title "${title%%.*}" "${chapter[@]}" -i "$WORK_FOLDER/bin/$DVD_ID" "${maps[@]}" \
            -c copy -map_metadata 0 -map_chapters 0 -disposition:s 0 "$new" 2>>"$LOGDIR/subtitles.log" \
        && check_length "$new" "$seconds"
    then
        mv "$new" "$file"
    else
        rm -f "$new"
        return 1
    fi
}

# handbrake TITLE SECONDS OUTPUT OPTION...   Encode one title, or one chapter of it (3.1), and check it.
# dvdnav follows the disc's commands, and some end a title early (e.g. after a
# 2 s first cell). If the length is wrong, try again reading the cells in order.
# A chapter is read from its split file if there is one, else from the copy of the disc.
function handbrake {
    local nav navs=("" --no-dvdnav) out="$3" seconds="$2" split title="$1"
    local source=(-i "$WORK_FOLDER/bin/$DVD_ID" -t "${title%%.*}")
    shift 3
    if [[ "$title" == *.* ]]; then
        split="$(split_file "${WORK_FOLDER##*/}" "$title")"
        if [[ -f "$split" ]]; then source=(-i "$split") navs=(""); else source+=(-c "${title#*.}"); fi
    fi
    for nav in "${navs[@]}"; do
        nice -n 10 HandBrakeCLI "${source[@]}" -f av_mkv --markers \
            ${nav:+"$nav"} --comb-detect --decomb "$@" -o "$out" </dev/null >/dev/null 2>>"$LOGDIR/handbrake.log" \
            || continue
        # HandBrake can exit 0 after a failed encode, so check the length too.
        check_length "$out" "$seconds" && return 0
    done
    return 1
}

# encode_<REZ> TITLE SECONDS OUTPUT
function encode_FULL {
    handbrake "$@" -e x265_10bit --encoder-preset medium -q 16 --crop-mode none --auto-anamorphic \
        --all-audio -E copy --audio-copy-mask ac3,eac3,dts,mp2 --audio-fallback ac3 --all-subtitles
}

function encode_MEDIUM {
    handbrake "$@" -e x265_10bit --encoder-preset medium -q 28 --crop-mode auto --auto-anamorphic \
        --first-audio -E av_aac -B 128 --mixdown stereo --subtitle-lang-list eng --all-subtitles
}

function encode_LOW {
    # 100MB per 2 hours is 111kbps in all: 48 audio, 60 video, the rest overhead.
    handbrake "$@" -e svt_av1_10bit --encoder-preset 6 -b 60 --multi-pass --maxHeight 360 \
        --crop-mode auto --first-audio -E opus -B 48 --mixdown stereo
}

# The queue is one text file per resolution in $DVDS/queue. Each line is one title to encode:
# label<TAB>title<TAB>seconds. A line stays in its file until the encode ends, so an interrupted encode is started again
# by the next run.

# Change a queue file safely while the ripper and the transcoder both use it.
# queue_edit add|remove REZ LINE
function queue_edit {
    local file="$DVDS/queue/$2"
    (
        flock 8 || exit 1
        touch "$file" || exit 1
        case $1 in
            add)    grep -qxF -- "$3" "$file" || printf '%s\n' "$3" >>"$file" ;;
            remove) gawk -v line="$3" '$0 != line' "$file" >"$file.new" && mv "$file.new" "$file" ;;
        esac
    ) 8>"$DVDS/queue/.lock"
}

# Queue every title of a by-label folder that is not transcoded yet, unless it is more damaged than its limit.
function queue_dvd {
    local label="$1" rez seconds title type
    local -A types=()
    load_dvd "$label" || return 1
    while IFS=$'\t' read -r title seconds type _; do types[$title]="$type"; done < <(dvd_titles)
    for rez in $DVD_REZ; do
        while IFS=$'\t' read -r title seconds; do
            [[ -f "$(transcoded_file "$rez" "$label" "$title")" ]] && continue
            too_damaged "${title%%.*}" "${types[$title]}" && continue
            queue_edit add "$rez" "$label"$'\t'"$title"$'\t'"$seconds" || return 1
        done <"$WORK_FOLDER/info/titles.tsv"
    done
}

# Print the part of a file name that tells a title: t03 for title 3, t03c01 for its chapter 1 (3.1).
function title_tag {
    local chapter=
    [[ "$1" == *.* ]] && chapter="$(printf 'c%02d' "$((10#${1#*.}))")"
    printf 't%02d%s' "$((10#${1%%.*}))" "$chapter"
}

# Print where a transcoded title goes: transcoded_file REZ LABEL TITLE
function transcoded_file {
    printf '%s/by-label/%s/HandBrake-%s/%s-%s.mkv\n' "$DVDS" "$2" "$1" "$2" "$(title_tag "$3")"
}

# Print where a chapter, copied out of its title with its streams unchanged, is kept: split_file LABEL TITLE.CHAPTER
function split_file {
    printf '%s/by-label/%s/split/%s-%s.mkv\n' "$DVDS" "$1" "$1" "$(title_tag "$2")"
}

# Print the next job as REZ<TAB>line, from the first queue that has one.
function next_job {
    local rez line
    for rez in $DVD_REZ; do
        line="$(grep -m 1 . "$DVDS/queue/$rez" 2>/dev/null)" && printf '%s\t%s\n' "$rez" "$line" && return
    done
    return 1
}

# Encode one queued title: transcode_title REZ LABEL TITLE SECONDS
function transcode_title {
    local rez="$1" label="$2" title="$3" seconds="$4" out partial bad_subs
    out="$(transcoded_file "$rez" "$label" "$title")"
    partial="${out%.mkv}.partial.mkv"
    [[ -f "$out" ]] && return
    load_dvd "$label" && mkdir -p "${out%/*}" || return 1
    echo "$(date '+%F %T') $rez $out"
    if ! "encode_$rez" "$title" "$seconds" "$partial"; then
        echo "FAILED: $out, see $LOGDIR/handbrake.log"
        return 1
    fi
    # A subtitle problem is not worth repeating hours of encoding for. Leave a marker for the report instead.
    bad_subs="$WORK_FOLDER/info/bad-subtitles-$rez-$title"
    rm -f "$bad_subs"
    if [[ -n "${DVD_SUBTITLES[$rez]}" ]] \
        && ! add_subtitles "$partial" "$title" "$seconds" "${DVD_SUBTITLES[$rez]}"; then
        echo "WARNING: subtitles may be wrong in $out, see $LOGDIR/subtitles.log"
        : >"$bad_subs"
    fi
    mv "$partial" "$out" || return 1
    [[ -z "$(jellyfin_folders "$rez")" ]] || jellyfin_dvd "$label" || true
}

# Queue the given labels, or everything unfinished, and make sure the transcoder is running. Failed titles leave the
# queue; run --transcode to try them again.
function transcode_dvds {
    local label rv=0
    mkdir -p "$DVDS/queue"
    [[ $# -eq 0 ]] && set -- $(cd "$DVDS/by-label" && ls)
    for label; do queue_dvd "$label" || rv=1; done
    command -v HandBrakeCLI >/dev/null || { echo "Missing HandBrakeCLI: sudo apt install handbrake-cli"; return 1; }
    if ! next_job >/dev/null; then
        echo "Nothing to transcode."
        return $rv
    fi
    start_transcoder || return 1
    echo "Transcoding in the background. To see how far it is: $TROGNAME.sh --status"
    return $rv
}

# One transcoder works through the queues, in the background. Its pid is in $DVDS/queue/transcoder.pid while it runs.
TRANSCODER_PID_FILE="$DVDS/queue/transcoder.pid"
# While this file is there, the transcoder stops after the title it is on, and starts no other. Delete it to continue:
# the next disc queued, or rip.sh --transcode, starts the transcoder again.
TRANSCODER_PAUSE_FILE="$DVDS/queue/transcode.pause"

# Is the transcoder running? The pid must still be a dvd-transcode.sh, or a transcoder started by an older rip.sh
# (rip.sh --transcoder), not a reused one.
function transcoder_running {
    local pid
    pid="$(cat "$TRANSCODER_PID_FILE" 2>/dev/null)" && [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline" | grep -qE -- '/dvd-transcode\.sh|\.sh --transcoder'
}

# Start the transcoder, unless it is running. The queue lock makes this safe against a transcoder that is just deciding
# to stop.
function start_transcoder {
    (
        flock 8 || exit 1
        transcoder_running && exit 0
        # A background job of a script is not a process group leader, so setsid does not fork, and $! is the transcoder
        # itself.
        setsid "$TROGDIR/dvd-transcode.sh" </dev/null >>"$DVDS/queue/transcoder.log" 2>&1 8>&- 9>&- &
        echo $! >"$TRANSCODER_PID_FILE"
    ) 8>"$DVDS/queue/.lock"
}

# Do the files the transcoder loads have no syntax errors?
function transcoder_files_ok {
    local file
    for file in rip-utils dvd-utils dvd-identify dvd-jellyfin dvd-damage dvd-transcode; do
        bash -n "$TROGDIR/$file.sh" 2>/dev/null || return 1
    done
}

# The transcoder: encode the next queued title, then start dvd-transcode.sh again with exec, so each title is done by
# the newest code. Stops when the queues are empty. Started by start_transcoder, never by hand.
function transcoder {
    local job rez label title seconds
    # The lock is inherited across exec, so keep it rather than reopen it, which would let it go. Old style transcoders
    # (one per disc) use it too.
    [[ -e /proc/$$/fd/9 ]] || exec 9>"$DVDS/queue/.transcode.lock"
    flock 9
    while :; do
        # Under the queue lock, so that a title queued meanwhile is not missed.
        job="$( {
            flock 8 || exit 1
            if [[ -e "$TRANSCODER_PAUSE_FILE" ]]; then
                echo >&2 "$(date '+%F %T') paused: $TRANSCODER_PAUSE_FILE is there"
            else
                next_job && exit
            fi
            # Nothing to do, or paused: stop. A disc queued from now on starts a new one.
            [[ "$(cat "$TRANSCODER_PID_FILE" 2>/dev/null)" == $$ ]] && rm -f "$TRANSCODER_PID_FILE"
            exit 1
        } 8>"$DVDS/queue/.lock" )" || return 0
        IFS=$'\t' read -r rez label title seconds <<<"$job"
        echo "$(date '+%F %T') $rez $label title $title"
        transcode_title "$rez" "$label" "$title" "$seconds" >>"$DVDS/by-label/$label/log/transcode.log" 2>&1 \
            || echo "FAILED, see $DVDS/by-label/$label/log/transcode.log"
        queue_edit remove "$rez" "${job#*$'\t'}" || return 1
        write_report "$label" >/dev/null
        # Files with errors would stop transcoding: keep the code loaded instead.
        if transcoder_files_ok; then
            exec "$TROGDIR/dvd-transcode.sh"
        fi
        echo "The transcoder's files have errors, carrying on with the version loaded before"
    done
}

# Transcode in the background if any title of a disc lacks a copy.
function transcode_missing {
    local rez title seconds
    for rez in $DVD_REZ; do
        while IFS=$'\t' read -r title seconds; do
            [[ -f "$(transcoded_file "$rez" "$1" "$title")" ]] || { transcode_dvds "$1"; return; }
        done <"$WORK_FOLDER/info/titles.tsv"
    done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    transcoder
    exit $?
fi

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
