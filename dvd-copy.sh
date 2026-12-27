#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# dvd-copy.sh: copying a DVD with vobcopy, and the checks around it.
# Sourced by rip.sh. It only defines settings and functions: sourcing it starts
# nothing.

# Mount the disc in $DEVICE, without root, and print where. An existing mount can
# be left over from the previous disc, so it is never trusted but made afresh.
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

# Read 20 spots spread over the disc, and fail if 3 of them are damaged. Copying
# such a disc can take days. Set DVD_SKIP_CHECK=1 to copy it anyway.
function check_readable {
    local blocks i block error tried=0 bad=0
    [[ -n "$DVD_SKIP_CHECK" ]] && return
    blocks=$(( $(cat "/sys/block/${DEVICE##*/}/size") / 4 ))
    for i in {0..19}; do
        block=$(( blocks * (2 * (i * 7 % 20) + 1) / 40 ))
        (( ++tried ))
        error="$(LC_ALL=C timeout 30 "$DD" if="$DEVICE" of=/dev/null bs=2048 skip="$block" count=1 iflag=direct 2>&1)" && continue
        # Damage is reported as "No data available", or takes forever. "Input/output
        # error" is normal: copy protection refuses to read a spot this way.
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

# List VIDEO_TS file names and sizes, to compare a copy with its disc.
function list_video_ts {
    find "$1" -maxdepth 1 -type f -printf '%f %s\n' | tr '[:lower:]' '[:upper:]' | sort
}

# Copy the DVD in $DEVICE, then transcode it in the background. The layout, ids
# and resolutions are described at the top of this section.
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
    local mnt disc rv udev="$INFO/udevadm.out"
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
        mkdir -p "$WORK_FOLDER/bin"
        vobcopy --mirror -x -f --name "$DVD_ID" --input-dir "$mnt" \
            --output-dir "$WORK_FOLDER/bin" -L "$LOGDIR" </dev/null
        rv=$?
        # vobcopy does not notice when the disc is swapped, and mixes the two.
        if [[ "$(disc_fingerprint)" != "$disc" ]]; then
            rm -rf "$WORK_FOLDER/bin/$DVD_ID"
            echo "The disc was changed or removed while it was being copied. Deleted the copy."
            return 1
        fi
        [[ $rv -eq 0 ]] || { echo "vobcopy failed"; return 1; }
        # Don't trust the exit status alone: every file must be there, full size.
        if ! diff <(list_video_ts "$mnt/VIDEO_TS") <(list_video_ts "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS"); then
            echo "vobcopy output does not match the disc"
            return 1
        fi
        : >"$WORK_FOLDER/bin/.done"
        breakpoint "Copied disc" "WORK_FOLDER" -n
    fi
}
