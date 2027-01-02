#!/bin/bash
#
# dvd-copy.sh: copying a DVD with dvdbackup, the checks around it, and reading damaged areas again.
# An include file that only defines settings and functions, and is not itself executed.

# Mount the disc in $DEVICE, without root, and print where. An existing mount can be left over from the previous disc,
# so it is never trusted but made afresh.
function dvd_mountpoint {
    local mnt
    while findmnt -n "$DEVICE" >/dev/null; do
        udisksctl unmount -b "$DEVICE" >/dev/null 2>&1 && continue
        echo 1>&2 "Can not unmount $DEVICE, something is using it. See: fuser -vm $DEVICE"
        return 1
    done
    udisksctl mount -b "$DEVICE" >/dev/null 2>&1
    mnt="$(findmnt -n -o TARGET "$DEVICE" | head -1)"
    [[ -n "$mnt" ]] && echo "$mnt"
}

# Read 20 spots spread over the disc, and fail if 3 of them are damaged. Copying such a disc can take days. Set
# DVD_SKIP_CHECK=1 to copy it anyway.
function check_readable {
    local blocks i block error tried=0 bad=0
    [[ -n "$DVD_SKIP_CHECK" ]] && return
    blocks=$(( $(cat "/sys/block/${DEVICE##*/}/size") / 4 ))
    for i in {0..19}; do
        block=$(( blocks * (2 * (i * 7 % 20) + 1) / 40 ))
        (( ++tried ))
        error="$(LC_ALL=C timeout 30 "$DD" if="$DEVICE" of=/dev/null bs=2048 skip="$block" count=1 iflag=direct 2>&1)" \
            && continue
        # Damage is reported as "No data available", or takes forever. "Input/output error" is normal: copy protection
        # refuses to read a spot this way.
        if [[ $? -ne 124 && "$error" != *"No data available"* ]]; then
            [[ "$error" == *"Input/output error"* ]] && continue
            echo "Can not check the disc for damage: ${error%%$'\n'*}"
            echo "To copy it anyway: DVD_SKIP_CHECK=1 $TROGDIR/$TROGNAME.sh"
            return 1
        fi
        echo "Damaged spot at block $block of $blocks"
        if (( ++bad == 3 )); then
            echo "The disc is damaged or dirty: $bad of $tried spots can not be read. Clean it, or try another drive."
            echo "To copy it anyway: DVD_SKIP_CHECK=1 $TROGDIR/$TROGNAME.sh"
            return 1
        fi
    done
    (( bad == 0 )) || echo "WARNING: $bad of $tried spots can not be read. Parts of the copy may be damaged."
}

# List the names and sizes of the VIDEO_TS files that hold data, to compare a copy with its disc. dvdbackup does not
# make a file for an empty one, such as the menu VTS_nn_0.VOB of a title set with no menu.
function list_video_ts {
    find "$1" -maxdepth 1 -type f -size +0 -printf '%f %s\n' | tr '[:lower:]' '[:upper:]' | sort
}

# Check that every NAV pack of a copy is where it belongs. A NAV pack starts each piece of video and holds its own block
# number, counted from the start of its menu .VOB, or of the titles of its title set (VTS_nn_1.VOB, VTS_nn_2.VOB... as
# one file). A copy with blocks in the wrong place plays wrong, or stops: a bad copy program can make one, and the sizes
# of its files can still be right. Prints a line for each file that has NAV packs in the wrong place.
# misplaced_blocks VIDEO_TS
function misplaced_blocks {
    local bad=0 dir="$1" file name part start
    for file in "$dir"/*.[Vv][Oo][Bb]; do
        [[ -f "$file" ]] || continue
        name="${file##*/}" name="${name^^}" start=0
        if [[ "$name" =~ ^VTS_[0-9][0-9]_([2-9])\.VOB$ ]]; then
            for (( part = 1; part < BASH_REMATCH[1]; part++ )); do
                (( start += $(stat -c %s "$dir/${name:0:7}$part.VOB") / 2048 ))
            done
        fi
        # Each NAV pack: "00 00 01 BF 03 D4 00" at byte 38 of its block, then the block number.
        LC_ALL=C gawk -b -v start="$start" -v name="$name" '
            # The byte at position i of the record, as a number.
            function byte(i) { return ord[substr($0, i, 1)] }
            BEGIN { nav = -1; RS = "\x00\x00\x01\xbf\x03\xd4\x00"; for (i = 0; i < 256; i++) ord[sprintf("%c", i)] = i }
            {
                if (nav >= 0 && length($0) >= 4) {
                    navs++
                    if (((byte(1) * 256 + byte(2)) * 256 + byte(3)) * 256 + byte(4) != start + nav) wrong++
                }
                at = pos + length($0); pos = at + length(RT)
                nav = (RT != "" && at % 2048 == 38) ? (at - 38) / 2048 : -1
            }
            END {
                if (wrong) printf "%s: %d of its %d NAV packs are not where they belong\n", name, wrong, navs
                exit wrong > 0
            }' "$file" || bad=1
    done
    return $bad
}

# Copy the DVD in $DEVICE, then transcode it in the background. The layout, ids and resolutions are described at the top
# of this section.
# Runs incrementally, like rip_cd: each finished stage leaves a .done file.
function rip_dvd {
    if [[ ! -w "$WORK_FOLDER" || ! -r "$INFO/wodim.out" || ! -r "$INFO/udevadm.out" ]]; then
        echo "rip_dvd: $WORK_FOLDER is not a usable work folder"
        eject_dvd
        return 1
    fi
    if ! rip_dvd_disc; then
        echo 1>&2 "rip_dvd: FAILED, see $WORK_FOLDER. Reinsert the disc to retry."
        cd "$DVDS"
        eject_dvd
        return 1
    fi
    cd "$DVDS"
    eject_dvd

    # The rest works from the copy in bin/ and does not need the disc.
    load_dvd "$DVD_LABEL" && write_report "$DVD_LABEL"
    echo "What was decided, and how to change it: $WORK_FOLDER/info/report.md"
    # Transcoding takes hours, so it runs in the background.
    transcode_dvds "$DVD_LABEL" || true
}

# Everything that needs the disc in the drive.
function rip_dvd_disc {
    local disc mnt udev="$INFO/udevadm.out"
    disc="$(disc_fingerprint)" || { echo "Can not read $DEVICE"; return 1; }
    check_readable || return 1
    mnt="$(dvd_mountpoint)" || { echo "Can not mount $DEVICE"; return 1; }

    # Gather ids. The disc id names the main folder.
    ID_DVDID="$(get_dvd_crc64 "$mnt")" || { echo "Can not compute disc id"; return 1; }
    lsdvd -Oj "$mnt" >"$INFO/lsdvd.json" 2>"$INFO/lsdvd.err"
    jq -e '.track | length > 0' "$INFO/lsdvd.json" >/dev/null || { echo "lsdvd found no titles"; return 1; }
    ID_DVDMD5="$(jq -r '.dvddiscid // empty'         "$INFO/lsdvd.json")"
    ID_VOL="$(   sed -n 's/^ID_FS_LABEL=//p'         "$udev")"
    ID_UUID="$(  sed -n 's/^ID_FS_UUID=//p'          "$udev")"
    ID_VSID="$(  sed -n 's/^ID_FS_VOLUME_SET_ID=//p' "$udev")"
    ID_POS="$(  get_dvd_pos "$mnt")"
    DVD_VOLUME="$(get_dvd_volume "$mnt")"
    DVD_ID="$ID_DVDID"
    DVD_LABEL="DVDID:$ID_DVDID"

    # Continue in the existing folder if this disc has been seen before.
    ORIG_WORK_FOLDER="$WORK_FOLDER"
    WORK_FOLDER="$DVDS/by-label/$DVD_LABEL"
    if [[ -d "$WORK_FOLDER" ]]; then
        echo "Disc work folder already exists, changing to: $WORK_FOLDER"
        cd "$WORK_FOLDER" && rm -rf "$ORIG_WORK_FOLDER"
    else
        mv -T "$ORIG_WORK_FOLDER" "$WORK_FOLDER" && cd "$WORK_FOLDER" || return 1
    fi
    LOGDIR="$WORK_FOLDER/log"
    LOGFILE="$LOGDIR/rip.log"
    INFO="$WORK_FOLDER/info"

    if [[ ! -f "$INFO/.done" ]]; then
        local type id
        {
            printf 'export MEDIA_ID=%q\nexport MEDIA_LABEL=%q\n' "$DVD_ID" "$DVD_LABEL"
            printf 'export DVD_ID=%q\nexport DVD_LABEL=%q\n'     "$DVD_ID" "$DVD_LABEL"
            for type in DVDID VOL DVDMD5 UUID VSID POS; do
                id="ID_$type"
                [[ -n "${!id}" ]] && printf 'export ID_%s=%q\nexport LABEL_%s=%q\n' \
                    "$type" "${!id}" "$type" "$type:${!id}"
            done
            [[ -n "$DVD_VOLUME" ]] && printf "export DVD_VOLUME=%q\n" "$DVD_VOLUME"
        } >"$INFO/vars.sh"
        : >"$INFO/.done"
    fi
    link_dvd_id dvdid  "$ID_DVDID"
    # Discs of a set often share a label, so add the volume number: LABEL-2of4
    link_dvd_id vol    "$ID_VOL${ID_VOL:+${DVD_VOLUME:+-$DVD_VOLUME}}"
    link_dvd_id dvdmd5 "$ID_DVDMD5"
    link_dvd_id uuid   "$ID_UUID"
    link_dvd_id vsid   "$ID_VSID"
    link_dvd_id pos    "$ID_POS"
    breakpoint "Got disc info" "WORK_FOLDER DVD_LABEL ID_VOL" -n

    if [[ ! -f "$WORK_FOLDER/bin/.done" ]]; then
        copy_dvd "$mnt" "$disc" || return 1
        breakpoint "Copied disc" "WORK_FOLDER" -n
    elif [[ -f "$INFO/damage.tsv" ]]; then
        repair_dvd "$disc" || return 1
    fi
}

# Copy the disc with dvdbackup. A block it can not read, it skips and leaves as
# zeros. find_damage then says which titles that damages.   copy_dvd MOUNT DISC
function copy_dvd {
    local disc="$2" log="$LOGDIR/dvdbackup.log" mnt="$1" rv
    command -v dvdbackup >/dev/null || { echo "Missing dvdbackup: sudo apt install dvdbackup"; return 1; }
    rm -rf "$WORK_FOLDER/bin/$DVD_ID"   # an unfinished copy
    mkdir -p "$WORK_FOLDER/bin"
    echo "Copying the disc, see $log"
    dvdbackup -M -r B -S 65536 -p -i "$DEVICE" -o "$WORK_FOLDER/bin" -n "$DVD_ID" </dev/null 2>&1 | tee "$log"
    rv=${PIPESTATUS[0]}
    echo
    # The copy would mix two discs if this one was swapped.
    if [[ "$(disc_fingerprint)" != "$disc" ]]; then
        rm -rf "$WORK_FOLDER/bin/$DVD_ID"
        echo "The disc was changed or removed while it was being copied. Deleted the copy."
        return 1
    fi
    [[ $rv -eq 0 ]] || { echo "dvdbackup failed, see $log"; return 1; }
    # Don't trust the exit status alone: every file must be there, full size.
    if ! diff <(list_video_ts "$mnt/VIDEO_TS") <(list_video_ts "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS"); then
        echo "The copy does not match the disc"
        return 1
    fi
    if ! misplaced_blocks "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS"; then
        echo "The copy has blocks in the wrong place. Is the dvdbackup in use the fixed one? See CLAUDE.md"
        return 1
    fi
    dvdbackup_skipped "$log" "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS" | find_damage || return 1
    tell_damage
    : >"$WORK_FOLDER/bin/.done"
}

# Read the damaged areas of a copy again, from the disc in the drive: the same disc cleaned, or another copy of it.
# dvdbackup copies each damaged title set again into repair/, and each block it can read now replaces the zeros in bin/.
# The titles whose damage changes are transcoded again.   repair_dvd DISC
function repair_dvd {
    local areas before bin="$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS" disc="$1" log rv set tmp="$WORK_FOLDER/repair"
    local chapter file first last rez title what
    command -v dvdbackup >/dev/null || { echo "Missing dvdbackup: sudo apt install dvdbackup"; return 1; }
    before="$(cat "$INFO/damage.tsv")"
    areas="$(cat "$INFO/skipped.tsv")"
    for set in $(gawk '$4 != "-" && $4 != "menu" { print $1 }' <<<"$areas" | sort -u); do
        log="$LOGDIR/repair-$set.log"
        rm -rf "$tmp"
        echo "The copy is damaged. Reading title set ${set:4:2} again, see $log"
        dvdbackup -T "$((10#${set:4:2}))" -r B -p -i "$DEVICE" -o "$tmp" -n "$DVD_ID" </dev/null 2>&1 | tee "$log"
        rv=${PIPESTATUS[0]}
        echo
        if [[ "$(disc_fingerprint)" != "$disc" ]]; then
            rm -rf "$tmp"
            echo "The disc was changed or removed while it was being read. Nothing was repaired."
            return 1
        fi
        (( rv == 0 )) || { rm -rf "$tmp"; echo "dvdbackup failed, see $log"; return 1; }
        if ! misplaced_blocks "$tmp/$DVD_ID/VIDEO_TS"; then
            rm -rf "$tmp"
            echo "What was read again has blocks in the wrong place. Nothing was repaired."
            return 1
        fi
        areas="$(repaired_areas "$set" "$(dvdbackup_skipped "$log" "$tmp/$DVD_ID/VIDEO_TS")" <<<"$areas" \
            | while read -r what file first last; do
                if [[ "$what" == copy ]]; then
                    copy_blocks "$tmp/$DVD_ID/VIDEO_TS" "$bin" "$file" "$first" "$last" || exit 1
                else
                    echo "$file $first $last"
                fi
            done)" || { rm -rf "$tmp"; echo "Can not copy the blocks read now into $bin"; return 1; }
        rm -rf "$tmp"
    done
    find_damage <<<"$areas" || return 1
    # A title whose damage changed was transcoded with zeros: do it again.
    for title in $(gawk -F'\t' 'FILENAME == ARGV[1] { now[$1] = $2; next } now[$1] != $2 { print $1 }' \
            <(cat "$INFO/damage.tsv" 2>/dev/null) <(echo "$before")); do
        # And its chapters chosen on their own, as 3.1, and the copies split out of it.
        for chapter in "$title" $(gawk -F'\t' -v t="$title." 'index($1, t) == 1 { print $1 }' "$INFO/titles.tsv"); do
            [[ "$chapter" == *.* ]] && rm -f "$(split_file "$DVD_LABEL" "$chapter")"
            for rez in $DVD_REZ; do
                rm -f "$(transcoded_file "$rez" "$DVD_LABEL" "$chapter")"
            done
        done
    done
    tell_damage
}

# Say which titles are damaged, if any.
function tell_damage {
    local percent title
    if [[ ! -f "$INFO/damage.tsv" ]]; then
        [[ -f "$INFO/skipped.tsv" ]] && echo "Some blocks could not be read, but no title plays them."
        return 0
    fi
    while IFS=$'\t' read -r title _ _ percent _; do
        echo "Title $title is damaged: $percent% could not be read."
    done <"$INFO/damage.tsv"
}

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
