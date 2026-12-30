#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# rip.sh: the main driver. Waits for a disc and rips it. The rest is in the files
# sourced below.

#════════════════════════════════════════════════════╡ Run check ╞═══════════════════════════════════════════════════════

# Are we root? Better not be!
if [[ $(id -u) -eq 0 ]] ; then
   echo "DO NOT run as root."
   exit 1
fi

#═══════════════════════════════════════════════════╡ Global Vars ╞══════════════════════════════════════════════════════

export TROGDIR="$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd )"
export TROGNAME="$(basename "${BASH_SOURCE[0]%.*}")"

#───────────────────────────────────────────────────( media  folders )─────────────────────────────────────────────────────

if [[ -z "$HOME" ]]; then
    echo 2>&1 "$HOME must be set"
    exit 1
fi

#───────────────────────────────────────────────────( sourced files )─────────────────────────────────────────────────────

source "$TROGDIR/rip-utils.sh"       # settings, config file, and drive logic for any disc
source "$TROGDIR/cd-copy.sh"         # CDs
source "$TROGDIR/dvd-utils.sh"       # DVDs: ids, status, report; it sources dvd-identify.sh and dvd-jellyfin.sh
source "$TROGDIR/dvd-copy.sh"        # DVDs: copying the disc
source "$TROGDIR/dvd-transcode.sh"   # DVDs: transcoding, and the background transcoder

#───────────────────────────────────────────────────( data folders )─────────────────────────────────────────────────────
# Media directories

for MEDIA_PATH in "${media_paths[@]}"; do
    if [[ ! -d "$MEDIA_PATH" ]]; then
        echo $MEDIA_PATH does not exist, skipping it
        continue
    fi
    mkdir -p "$MEDIA_PATH/by-label" # actual storage folder. For CD's either MCN or MBID. For DVD's [TBD].
done
mkdir -p "$CDS/by-mcn"   # links to disks by MCN (Media Catalog Number). DVDs have none.
mkdir -p "$CDS/by-fdbid" # links to disks by FreeDB Disk Id.
mkdir -p "$CDS/by-mbid"  # links to disks by Music Brainz Id.
mkdir -p "$CDS/by-mbdid" # links to disks by Music Brainz Disk Id.
mkdir -p "$CDS/by-isrc"  # links to disks by International Standard Recording Code (per track).
mkdir -p "$CDS/by-iswc"  # links to disks by International Standard Musical Work Code (per track).
mkdir -p "$CDS/by-artist-title" # links to tracks by artist and song title (per track)
mkdir -p "$CDS/jellyfin" # links to disks using jellyfin folder/track organization

echo DEVICE="$DEVICE"
echo HOME="$HOME"
echo CONFIG_FILE="$CONFIG_FILE"
echo CDS="$CDS"
echo DVDS="$DVDS"
echo -n "media_paths: "; for kind in "${!media_paths[@]}"; do echo -n "$kind=${media_paths[$kind]} "; done; echo; echo

#════════════════════════════════════════════════╡ Setup and Cleanup ╞═══════════════════════════════════════════════════

trap 'cleanup $?' EXIT INT

#═════════════════════════════════╡ FUNCTIONS ╞═════════════════════════════════

#───────────────────────────────────( usage )───────────────────────────────────

function usage {
cat <<EOF
USAGE: $(basename "${BASH_SOURCE[0]}") [-h] [-csmd] [-f PATTERN]

Options:
   -h | --help          Print this message and exit
   -c | --config        \`xdg-open\`s the configuration file in your \$EDITOR
   -c | --cd            \`xdg-open\`s CD directory
   -d | --dvd           \`xdg-open\`s DVD directory
   -s | --status        Show what is being copied, and the transcode queue
   --transcode [LABEL]  Transcode ripped DVDs that are not finished yet
   --jellyfin [LABEL]   Rebuild the jellyfin links and report.md of ripped DVDs
   --choose LABEL ...   Change what was decided about a DVD, see its info/report.md
   --damaged            List the damaged DVDs and titles, and whether they are transcoded
EOF

exit $1
}

function already_ripped {
     :
#    debug "Checking if CD is in database"
#    debug "grep [${disc_id}] [$DATAFILE]"
# 
#    local id_row=$(grep $disc_id "$DATAFILE")
#    [[ -z "$id_row"  ]] && {
#       debug "Not found in database"
#       return 1
#    }
#    
#    read -r cd_type id path <<< "$id_row"
#    debug "FOUND IN DATABASE: $id_row"
#    
#    # Sets global var of $FOUND_PATH, so we may access from the `case` statement,
#    # or later use in the script to auto-start the media.
#    declare -g FOUND_PATH=$path
#    return 0
}

#═══════════════════════════════════╡ BEGIN ╞═══════════════════════════════════
#─────────────────────────────────( argparse )──────────────────────────────────
# Couple quick helper options for viewing status and navigating to the specified
# directories a little more quickly:
if [[ $# -gt 0 ]] ; then
   case $1 in
      -h | --help)
            usage 0 ;;

      -s | --status)
            show_status
            exit $? ;;

      -C | --config)
            exec ${EDITOR:-vi} "$CONFIG_FILE" ;;

      -c | --cd*)
            if [[ -n $DISPLAY ]] ; then
               exec xdg-open "$CDS"
            else
               echo "$CDS"
            fi ;;

      -d | --dvd*)
            if [[ -n $DISPLAY ]] ; then
               exec xdg-open "$DVDS"
            else
               echo  "$DVDS"
            fi ;;

#     -f | --find)
#           shift
#           grep -iE "$1" "${DATAFILE}" | column -t
#           ;;

      --transcode)
            shift
            transcode_dvds "$@"
            exit $? ;;

      --transcoder)
            # A transcoder started by an older rip.sh comes here after each title.
            exec "$TROGDIR/dvd-transcode.sh" ;;

      --jellyfin)
            shift
            jellyfin_dvds "$@"
            exit $? ;;

      --choose)
            shift
            choose_dvd "$@"
            exit $? ;;

      --damaged)
            damaged_dvds
            exit $? ;;

      --disable)
            debug "Creating disable file"
            touch "${DATADIR}/disable"
            ;;

      --enable)
            debug "Removing disable file"
            rm "${DATADIR}/disable" 2>/dev/null
            ;;

      *)    usage 1 ;;
   esac
   
   exit -2
fi

# Don't do anything if --disable is set
if [[ -e "${DATADIR}/disable" ]] ; then
	debug "Disable file found. Exiting."
	exit -1
fi

#───────────────────────────────────( RUN )────────────────────────────────────

debug "ENGAGE"

declare -i rip_counter=0
MEDIA_WAIT=30   # seconds to wait for the drive to read a loaded disc
declare -i wait_count=0
while true ; do
    # Wait until the DVD/CD is actually mounted and readable.
    #
    # If we can successfully use `wodim` to read info from the CD/DVD, it's loaded.
    # Ref: https://linux.die.net/man/2/wodim 
    #
    # `wodim` seems to fully pause execution (if a disk is inserted) until we can proceed.
    DEVICE=$(echo /dev/sr?)
    WODIM_OUT="$(wodim dev=$DEVICE -atip 2>&1)"
    disk_loaded=$?
    # wodim can not open a disc that the desktop has already mounted.
    [[ 0 -ne $disk_loaded ]] && findmnt -n "$DEVICE" >/dev/null && disc_present && disk_loaded=0

    if [[ 0 -eq $disk_loaded ]]; then
        # disk loaded, ready to rip!
        if (( 0 != $wait_count%60 )); then
            echo
        fi
    elif (( 0 == $wait_count )); then
        echo -n ""
        printf "000 load media into $DEVICE ." "$minutes"
        wait_count=1
        sleep .3
        continue
    elif (( 0 == ($wait_count%60) )); then
        (( minutes=$wait_count/60 ))
        printf "\n%03d load media into $DEVICE ." "$minutes"
        ((wait_count++))
        sleep .3
        continue
    else
        echo -n .
        ((wait_count++))
        sleep .3
        continue
    fi

    # Wait until media is visible
    # Just because wodim can see that a disk is loaded, doesn't mean that the system knows any media info yet.
    # A dirty or damp disc can take the drive well over 10 seconds to read.
    wait_count=0
    while [[ $MEDIA_WAIT -ne $wait_count ]]; do
        UDEVADM_OUT="$(udevadm info -n $DEVICE -q property 2>/dev/null)"
        media_type=$(
            sed -nE 's#ID_CDROM_MEDIA_(CD|DVD).*#\1#p' <<< "$UDEVADM_OUT" \
            | tr '[:upper:]' '[:lower:]'
        )
        if [[ -n "$media_type" ]]; then
            break
        fi
        echo -n "."
        (( wait_count++ ))
        sleep 1
    done
    if [[ 0 -ne $wait_count ]]; then
        echo
    fi
    if [[ $MEDIA_WAIT -eq $wait_count ]]; then
        echo 1>&2 "Media can not be seen after $MEDIA_WAIT seconds. Clean the disc, or try another drive."
        eject
        wait_count=0
        continue
    fi
    wait_count=0

#cat <<<"
#WODIM_OUT
#$WODIM_OUT
#
#======================
#UDEVADM_OUT
#$UDEVADM_OUT
#"

    WORK_FOLDER="${media_paths[$media_type]}"
    if [[ -z "$WORK_FOLDER" ]]; then
        echo 1>&2 Do not know how to rip media_type "$media_type"
        eject
        wait_count=0
        continue
    fi
    export WORK_FOLDER="$WORK_FOLDER/work-$$"
    export LOGDIR="$WORK_FOLDER/log"
    export LOGFILE="$LOGDIR/rip.log"
    export INFO="$WORK_FOLDER/info"
echo media_type=\"$media_type\"
echo WORK_FOLDER=\"$WORK_FOLDER\"
echo LOGDIR=\"$LOGDIR\"
echo INFO=\"$INFO\"

    mkdir -p "$WORK_FOLDER"
    mkdir -p "$LOGDIR"
    mkdir -p "$INFO"

    cd $WORK_FOLDER
    cat >info/wodim.out   <<<"$WODIM_OUT"
    cat >info/udevadm.out <<<"$UDEVADM_OUT"

    echo rip $media_type
    rip_$media_type
   
done

exit $?
