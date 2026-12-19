#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4

_debug=true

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

export CDS=$HOME/CDs
export DVDS=$HOME/DVDs
declare -A media_paths=(cd "$CDS" dvd "$DVDS")

#───────────────────────────────────────────────────( config folders )─────────────────────────────────────────────────────

CONFIG_FILE="${HOME}/.config/media-magic/config"

#───────────────────────────────────────────────────( data folders )─────────────────────────────────────────────────────
# Media directories

for MEDIA_PATH in "${media_paths[@]}"; do
    if [[ ! -d "$MEDIA_PATH" ]]; then
        echo $MEDIA_PATH does not exist, skipping it
        continue
    fi
    mkdir -p "$MEDIA_PATH/by-label" # actual storage folder. For CD's either MCN or MBID. For DVD's [TBD].
    mkdir -p "$MEDIA_PATH/by-mcn"   # link by MCN (Media Catalog Number)
done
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

function cleanup {
   # TODO: HACKY_GARBAGE: :DEBUG:
   [[ $1 -gt 240 ]] && exit 0
   # [[ $1 -eq 0 && -n "$ORIG_WORK_FOLDER" ]] && rm -rf $ORIG_WORK_FOLDER

   # Gives us 15 exits of our 'own'.

   # sudo umount "$DEVICE" 2>/dev/null
   # eject

   # TODO: {{{
   #       ---
   #       Throw some better logging on here. It's possible to get line numbers
   #       with ${BASH_LINENO[@]}, and the function stack with ${FUNCNAME[@]}.
   #       Using the latest function and line# would be invaluable to help the
   #       user determine if an error occurred in our code, or from abcde,
   #       mkdir, or any other 'external' command.
   #
   #       Good discussion here:
   #       https://stackoverflow.com/questions/25492953/bash-how-to-get-the-call-chain-on-errors
   #
   #       Can write my own stack tracing function. That would actually be a
   #       very useful addition to @hre-utils.
   #       ---
   #       }}}
   # For now, until I get the above idea working:
   stacktrace=''
   if [[ ${#FUNCNAME[@]} -gt 1 ]] ; then
      stacktrace="${FUNCNAME[1]}"
   fi

   # Preserve exit status
   exit $1
}

#────────────────────────────────( load config )────────────────────────────────
# Shifted a few of the variables to a config file, for easier editing on the
# user end:
if [[ -e "${CONFIG_FILE}" ]]; then
    source "${CONFIG_FILE}"
fi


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
EOF

exit $1
}

#───────────────────────────────────( debug )───────────────────────────────────
# start out with no saving to log file. Won't save to log until LOGFILE is set
LOGFILE=/dev/null
function debug {
   local text=$1
   local lineno="${BASH_LINENO[0]}"
   local bash_source_0="${BASH_SOURCE[0]}"
   local fname="$(basename \"$bash_source_0\")"

   $_debug && printf "[${fname%.*}] DEBUG(%03d) ${text}\n" $lineno | tee -a "$LOGFILE"
}

#────────────────────────────( breakpoint )───────────────────────────
# bring up a shell so a developer can inspect
function breakpoint {
    local source="$(basename \"${BASH_SOURCE[0]}\")"
    local func="${FUNCNAME[1]}"
    local line="${BASH_LINENO[0]}"

    where="$1"; shift;
    vars="$1" ; shift;

    echo
    echo "\"$source\"@${line}! ${func}: $where"
    echo "$@"
    for v in $vars; do echo "$v=\"${!v}\""; done
#    echo "Exit to continue ripping."
#    bash
}

#──────────────────────────────────( get ids )──────────────────────────────────
function get_cd_id {
   # Given an output like the following: {{{
   #
   #   CD-ROM Track List (1 - 12)
   #  #: MSF       LSN    Type   Green? Copy? Channels Premphasis?
   #  1: 00:02:00  000000 audio  false  no    2        no
   #  2: 04:40:02  020852 audio  false  no    2        no
   #  3: 08:31:38  038213 audio  false  no    2        no
   #  4: 12:20:65  055415 audio  false  no    2        no
   #  5: 17:06:65  076865 audio  false  no    2        no
   #  6: 21:03:32  094607 audio  false  no    2        no
   #  7: 25:45:43  115768 audio  false  no    2        no
   #  8: 30:05:39  135264 audio  false  no    2        no
   #  9: 33:30:05  150605 audio  false  no    2        no
   # 10: 37:39:28  169303 audio  false  no    2        no
   # 11: 41:55:23  188498 audio  false  no    2        no
   # 12: 45:31:47  204722 audio  false  no    2        no
   #
   # Using the time offsets, in HH:MM:SS format, awking out non-digits.
   # Example:
   #     00:02:00  =>  000200
   #     04:40:02  =>  044002
   #     08:31:38  =>  083138
   # Then `md5sum` the entire result, as to not have a prohibitively long ID,
   # and thus directory name for the output. }}}

   # Parameters to pass to `cd-info` within the `awk` statement
   cd_info_params=(
      --no-ioctl --no-device-info --no-header
      --no-analyze --no-cddb --quiet
   )

   # Writing this to the CD_OUTPUT directory for later.
   declare -g cd_info=$(cd-info "${cd_info_params[@]}")

   disk_times=$(
      gawk '$4=="audio" {
                gsub(/:/, "")
                print $2
            }' <<< "$cd_info"
   )

   hashed=$( md5sum <<< "$disk_times" )
   echo "${hashed%% *}"
}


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
   # This should be a portable solution, as it only depends on reading the
   # length of every track in the DVD. Should we switch off `lsdvd`, there are
   # certainly other utilities that can provide title length to yield the same
   # result.
   #
   # Lengths should be in HH:MM:SS format, stripping (not rounding) trailing
   # miliseconds, with non-digit characters removed. Example transformation:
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

#──────────────────────────────────( ripping )──────────────────────────────────
# Creates lockfile to ensure we don't have 2 concurrently running `abcde`s. Runs
# in subshell & automatically drops the lock when ripping is completed.
function rip_cd {
    # rip_cd is structured to run incrementally.
    # Check if a chunk of work has been done, if not, do it.

    # ... and make sure this "smells" like we were called right
    # Check that:
    # - info file exists
    # - wodim info is in $INFO/wodim.out
    # - udevadm info is in $INFO/udevadm.out
    # If so, looks like a CD Work Folder. No guarantees, but should be ... we hope.
    if [[ -z "$WORK_FOLDER" ]]; then
        echo "rip_cd: \$WORK_FOLDER is not set"
        eject
        return
    elif [[ ! -d "$WORK_FOLDER" ]]; then
        echo "rip_cd: $WORK_FOLDER is not a folder"
        eject
        return
    elif [[ ! -r "$WORK_FOLDER" ]]; then
        echo "rip_cd: $INFO is not readable"
        eject
        return
    elif [[ ! -w "$WORK_FOLDER" ]]; then
        echo "rip_cd: $WORK_FOLDER is not writable"
        eject
        return
    elif [[ ! -d "$INFO" ]]; then
        echo "rip_cd: $INFO is not a folder"
        eject
        return
    elif [[ ! -r "$INFO" ]]; then
        echo "rip_cd: $INFO is not readable"
        eject
        return
    elif [[ ! -w "$INFO" ]]; then
        echo "rip_cd: $INFO is not writable"
        eject
        return
    elif [[ ! -r "$INFO/wodim.out" ]]; then
        echo "rip_cd: $INFO/wodim.out is not readable"
        eject
        return
    elif [[ ! -r "$INFO/udevadm.out" ]]; then
        echo "rip_cd: $INFO/udevadm.out is not readable"
        eject
        return
    fi

    # Build initial info, then check if we have already started ripping the CD.
    # If not, then move $WORK_FOLDER to where it should be, and cd there. If not, just cd there.
    # Next step will then continue the work in $CD_LABEL/info
    if [[ ! -f info/.done ]]; then
        echo -e "\nCreating info folder contents pass 1 in $INFO.\n"

        # info folder already exists, no need to create it, just cd into it.
        cd $INFO

        # clean up old work files, in case we are being rerun
        # any other old work files will be overwritten below, no need to clean them up.
        rm -rf abcde.*

        # Gather info

        # NOTE: We mostly defer generating LABEL_ variables until later. 
        # NOTE: But we need LABEL_MBDiscId and LABEL_MCN to set CD_LABEL below
        abcde -c ${TROGDIR}/abcde-rip.conf -N -d "$DEVICE"  -a id
            ABCDE_WORK_FOLDER=$(echo -n abcde.*)
            export ID_FreeDB=$(   cut -d ' ' -f 1 $ABCDE_WORK_FOLDER/cddbdiscid)
            # Music Brainz Disc Id IS NOT the Music Brainz ID. Confusing.
            export ID_MBDiscId=$( cut -d ' ' -f 1 $ABCDE_WORK_FOLDER/mbdiscid )
            export LABEL_MBDiscId=MBDID:$ID_MBDiscId
        cd-info    -C "$DEVICE" -A --no-device-info --no-disc-mode -I >cd-info.out
            export ID_MCN=$(      sed -nE 's#Media Catalog Number \(MCN\): (.*)#\1#p' <cd-info.out)

        if [[ "$ID_MCN" == "0000000000000" ]]; then
            echo "No Media Catalog Number! Whaaaaaaaaaat!!!!"
            ID_MCN=""
        else
            LABEL_MCN="MCN:$ID_MCN"
        fi

        # And generate CD_ID and CD_LABEL.
        # NOTE: We mostly defer generating LABEL_ variables until later. 
        # NOTE: But, we need CD_LABEL down below to set WORK_FOLDER and so must set it now.
        if [[ -n "$ID_MCN" ]]; then
            echo CD has Media Catalog Number, using it for CD_ID and CD_LABEL.
            CD_ID="$ID_MCN"
            CD_LABEL="$LABEL_MCN"
        elif [[ -n "$ID_MBDiscId" ]]; then
            echo CD has MediaBrainz DiscId, using it for CD_ID and CD_LABEL.
            CD_ID="$ID_MBDiscId"
            CD_LABEL="$LABEL_MBDiscId"
        fi

        # if we have already started ripping this CD, cd to existing folder, otherwise move work folder.
        ORIG_WORK_FOLDER=$WORK_FOLDER
        WORK_FOLDER="$CDS/by-label/$CD_LABEL"
        LOGDIR="$WORK_FOLDER/log"
        LOGFILE="$LOGDIR/rip.log"
        INFO="$WORK_FOLDER/info"
        if [[ -d "$WORK_FOLDER" ]]; then
            # okay, continuing where we left off. Just jump to the existing folder.
            # and remove the new work folder that let us figure that out.
            echo "Disk work folder already exists, changing to: $WORK_FOLDER"
            rm -rf $ORIG_WORK_FOLDER
        else
            echo "Disk work folder does not yet exist, Moving $ORIG_WORK_FOLDER to $WORK_FOLDER and changing to it"
            mv -T $ORIG_WORK_FOLDER $WORK_FOLDER
        fi
          
        cd $WORK_FOLDER
        breakpoint "got pass 1 disk info" \
            "WORK_FOLDER ORIG_WORK_FOLDER LOGFILE PWD" \
            "Got pass 1 disk info."

# TODO: Kill this block? We add them to var.sh below and source that.
        # Make 'em visible in subshells that we invoke for debugging  
        export WORK_FOLDER
        export ORIG_WORK_FOLDER
        export ID_FreeDB
        export ID_MBDiscId
        export ID_MCN
        export CD_ID
        export CD_LABEL
    fi

    # We are now in labeled CD folder, whether existing or new, let's continue
    if [[ ! -f info/.done ]]; then
        echo -e "\nCreating info folder pass 2 in $WORK_FOLDER.\n"
        cd $INFO
        cdparanoia - "$DEVICE" -Q --verbose >cdparanoia.out 2>&1
        # Music Brainz Disc Id IS NOT the Music Brainz ID. Confusing.
        abcde-musicbrainz-tool --discid "$ID_MBDiscId" --workdir . --command data
breakpoint "before moving stuff around." "WORK_FOLDER INFO ABCDE_WORK_FOLDER" "before moving stuff around."

        # Reorganize files from above
        [[ -f "$ABCDE_WORK_FOLDER/cddbdiscid" ]] && mv "$ABCDE_WORK_FOLDER/cddbdiscid" freedb.discid
        [[ -f "$ABCDE_WORK_FOLDER/mbdiscid"   ]] && mv "$ABCDE_WORK_FOLDER/mbdiscid"   mbrainz.discid
        [[ -f "$ABCDE_WORK_FOLDER/status"     ]] && mv "$ABCDE_WORK_FOLDER/status"     abcde-musicbrainz-tool.status
        [[ -f "asin.1"                        ]] && mv asin.1                          amazon.id
        [[ -f "mbid.1"                        ]] && mv mbid.1                          mbrainz.id
        [[ -f "cddbread.1"                    ]] && mv cddbread.1                      cddbread.txt
        [[ -d "$ABCDE_WORK_FOLDER"            ]] && rmdir "$ABCDE_WORK_FOLDER"

        # Gather IDs into env vars.
        ID_MCN=$(      sed -nE 's#Media Catalog Number \(MCN\): (.*)#\1#p' <cd-info.out)
        ID_FreeDB=$(   cut -d ' ' -f 1 freedb.discid)
        ID_MBDiscId=$( cut -d ' ' -f 1 mbrainz.discid)
        ID_MBID=$(     cat mbrainz.id)
        ID_Amazon=$(   cat amazon.id)
        if [[ "$ID_MCN" == "0000000000000" ]]; then
            ID_MCN=""
        fi

        CDDBTRACKINFO=$(cat  freedb.discid)
        MBTRACKINFO=$(  cat mbrainz.discid)

        # And generate "Labels" for each id. A label is TYPE:ID
        [[ -n "$ID_MCN"      ]] && LABEL_MCN="MCN:$ID_MCN"
        [[ -n "$ID_FreeDB"   ]] && LABEL_FreeDB="FDB:$ID_FreeDB"
        [[ -n "$ID_MBDiscId" ]] && LABEL_MBDiscId="MBDID:$ID_MBDiscId"
        [[ -n "$ID_MBID"     ]] && LABEL_MBID="MB:$ID_MBID"
        [[ -n "$ID_Amazon"   ]] && LABEL_Amazon="AMZ:$ID_Amazon"

        # Create bash file with all env vars
        : >vars.sh
        >> vars.sh echo "export CD_ID=\"$CD_ID\""
        >> vars.sh echo "export CD_LABEL=\"$CD_LABEL\""
        >> vars.sh echo "export MEDIA_ID=\"$CD_ID\""
        >> vars.sh echo "export MEDIA_LABEL=\"$CD_LABEL\""
        [[ -n "$ID_MCN"      ]] && >> vars.sh echo "export ID_MCN=\"$ID_MCN\""
        [[ -n "$ID_FreeDB"   ]] && >> vars.sh echo "export ID_FreeDB=\"$ID_FreeDB\""
        [[ -n "$ID_MBDiscId" ]] && >> vars.sh echo "export ID_MBDiscId=\"$ID_MBDiscId\""
        [[ -n "$ID_MBID"     ]] && >> vars.sh echo "export ID_MBID=\"$ID_MBID\""
        [[ -n "$ID_Amazon"   ]] && >> vars.sh echo "export ID_Amazon=\"$ID_Amazon\""
        [[ -n "$ID_MCN"      ]] && >> vars.sh echo "export LABEL_MCN=\"$LABEL_MCN\""
        [[ -n "$ID_FreeDB"   ]] && >> vars.sh echo "export LABEL_FDB=\"$LABEL_FreeDB\""
        [[ -n "$ID_MBDiscId" ]] && >> vars.sh echo "export LABEL_MBDiscId=\"$LABEL_MBDiscId\""
        [[ -n "$ID_MBID"     ]] && >> vars.sh echo "export LABEL_MBID=\"$LABEL_MBID\""
        [[ -n "$ID_Amazon"   ]] && >> vars.sh echo "export LABEL_Amazon=\"$LABEL_Amazon\""

        >> vars.sh echo 
        >> vars.sh echo "export CDDBTRACKINFO=\"$CDDBTRACKINFO\""
        >> vars.sh echo "export MBTRACKINFO=\"$MBTRACKINFO\""

        >> vars.sh echo 
        >> vars.sh echo "export WORK_FOLDER=\"$CDS/by-label/$CD_LABEL\""
exec 4>&1
>>vars.sh echo
>>vars.sh echo 'if [[ "$0" != "'"$0"'" ]]; then'
>>vars.sh echo '         echo V: vars.sh $0='"$0. Exit to continue ripping."
>>vars.sh echo '    1>&4 echo V: vars.sh $0='"$0. Exit to continue ripping."
>>vars.sh echo '    bash'
>>vars.sh echo 'fi'

        source vars.sh

#         # Generate cue file
#         abcde -c ${TROGDIR}/abcde-rip.conf -N -d "$DEVICE" -o flac -a id,cue
#         mv "$ABCDE_WORK_FOLDER/cue-${ID_FreeDB}.txt" abcde.cue
# breakpoint "after abcde -a cue" "PWD" -e "$(ls -lt abcde.cue)\n Got cue sheet."
# 
#         # Add lead in and lead out to cue file.
#         # Why are they not there? Who knows, since abcde internally computes them for other purposes,
#         # and relies upon them being in flac embedded cue files.
#         #
#         # Lead in and out in a cue files are expressed as samples.
#         # CD unit of data is the frame. 75 frames/second. 44100 samples/second
#         # Samples=Frames/75*44100
#         #
#         # grab the 4th field of the first track
#         LEAD_IN="$(<cd-info.out grep -E '^[ ]*1: ' | gawk -F ' ' '{print $3}')"
#         # grab the 4th field of the lead out track. Track 170 is the lead out track.
#         LEAD_OUT="$(<cd-info.out grep -E '^[ ]*170: ' | gawk -F ' ' '{print $3}')"
#         # And compute the number of samples for lead in and lead out;
#         # and subtract off the lead in from the lead out.
#         # Multiple before divide so we don't lose precision.
#         LEAD_OUT_SAMPLES=$(dc -e "$LEAD_OUT $LEAD_IN - 44100 * 75 / p")
#         LEAD_IN_SAMPLES=$( dc -e "$LEAD_IN             44100 * 75 / p")
#         sed -i -E "s#"dummy.wav".*#\"$CD_LABEL.flac\" FLAC#" abcde.cue
#         # echo   "  TRACK 170" >>abcde.cue
#         # printf "  INDEX 01 %02i:%02i:%02i\n" $(($LEAD_OUT/4500)) $((($LEAD_OUT/75)%60)) $(($LEAD_OUT%75))>>abcde.cue
#   
#         echo "REM lead-in      $LEAD_IN_SAMPLES"  >>abcde.cue
#         echo "REM lead-out 170 $LEAD_OUT_SAMPLES" >>abcde.cue

        sleep 1 # make sure .done timestamp is newer than anything else.
        : >.done
        breakpoint "Got disk info, and set ids and labels" \
            "PWD CD_ID CD_LABEL" \
            "Got disk info, and set ids and labels."
    fi
    # env vars set inside the above subshell are lost. Reclaim them.
    source $INFO/vars.sh

    # Link labeled CD folder to by-* folders if not linked yet
    cd "$CDS"
    (cd $CDS/by-fdbid; [[ -n "$ID_FreeDB"   && ! -e "$ID_FreeDB"   ]] && ln -s "../by-label/$CD_LABEL" "$ID_FreeDB")
    (cd $CDS/by-mbdid; [[ -n "$ID_MBDiscId" && ! -e "$ID_MBDiscId" ]] && ln -s "../by-label/$CD_LABEL" "$ID_MBDiscId")
    (cd $CDS/by-mbid;  [[ -n "$ID_MBID"     && ! -e "$ID_MBID"     ]] && ln -s "../by-label/$CD_LABEL" "$ID_MBID")
    (cd $CDS/by-mcn;   [[ -n "$ID_MCN"      && ! -e "$ID_MCN"      ]] && ln -s "../by-label/$CD_LABEL" "$ID_MCN")
    breakpoint "Created symlinks to \"$CD_LABEL\"" \
               "CD_LABEL ID_FreeDB ID_MBDiscId ID_MBID ID_MCN" \
               -n

    # WORK_FOLDER may have been updated above. 'cd' so curdir, pwd, etc know where we are in this shell.
    cd $WORK_FOLDER
    if [[ ! -f "$WORK_FOLDER/bin/$CD_LABEL.bin" ]]; then
        echo -e "\nUsing cdrdao to binary rip $DEVICE to $WORK_FOLDER/bin/$CD_LABEL.bin.\n"
        breakpoint "Ripping binary data" \
            "WORK_FOLDER CD_LABEL" \
            "Using cdrdao to binary rip $DEVICE to $WORK_FOLDER/bin/$CD_LABEL.bin."
        mv -f bin bin.$$ 2>/dev/null # Just in case bin existed, and was not a directory, save it.
        mkdir "$WORK_FOLDER/bin"
        cd "$WORK_FOLDER/bin"
        cdrdao read-cd --device "$DEVICE" --paranoia-mode 3 --read-raw --read-subchan rw \
            --datafile "$CD_LABEL.bin" "$CD_LABEL.toc"
        breakpoint "Ripped binary data" "PWD" -n
    fi

    if [[ ! -f "$WORK_FOLDER/flac-cd/.done" ]]; then
#       echo -e "\nUsing flac to transcode binary rip $CD_LABEL.bin to $CD_LABEL.flac.\n"
        mv -f flac-cd flac-cd.$$ 2>/dev/null # Just in case flac-cd existed, and was not a directory, save it.
        mkdir -p "$WORK_FOLDER/flac-cd"
        cd "$WORK_FOLDER/flac-cd"
#         flac --best --force-raw --sample-rate=44100 --channels=2 --bps=16 --endian=big --sign=signed \
#             --cuesheet="../info/abcde.cue" "../bin/$CD_LABEL.bin" -o "$CD_LABEL.flac"
#         # Embed the cue file we created.
#         #
#         # Okay, so flac doesn't embed the cue file we gave it, or even one based off of it.
#         # The lead out is wrong on the one it creates, which will screw up abcde.
#         metaflac --remove --block-type=CUESHEET "$CD_LABEL.flac"
#         metaflac --dont-use-padding --import-cuesheet-from=../info/abcde.cue "$CD_LABEL.flac"

        abcde -c ${TROGDIR}/abcde-rip.conf -N -P -j4 -1 -o flac -a default,cue,embedalbumart

#cueprint -t 'TRACK=%2n ARTIST="%P" ALBUM="%T" TITLE="%t"\n' ../flac-cd/MCN\:0081227127725.flac.cue
#sed <../info/cd-info.out -nE -e '/^TRACK/s#^TRACK *#TRACK=#' -e 's#ISRC: (.*)#ISRC="\1"#p' 
#join -a 2 ,isrc ,cue

        sleep 1
        : >.done

        breakpoint "transcoded cd to flac" "PWD" -n
    fi
    
    eject

    if [[ ! -f "$WORK_FOLDER/flac-tracks/.done-split" ]]; then
        echo -e "\nUsing flac to split tracks from ../flac-cd/$CD_LABEL.flac.\n"
        mkdir -p "$WORK_FOLDER/flac-tracks"
        cd "$WORK_FOLDER/flac-tracks"
        MBTRACKINFO=$MBTRACKINFO abcde -c ${TROGDIR}/abcde-rip.conf -N -d "../flac-cd/$CD_LABEL.flac" -o flac
        echo >.done-split
        breakpoint "tracks split" "PWD" -n
    fi

   if [[ ! -f "$WORK_FOLDER/flac-tracks/.done-tag" ]]; then
       cd "$CDS/by-label"
       NOW="$(date -u "+%Y-%m%B-%d@%H:%M:%S%:::z")"
       NOW=$NOW breakpoint "tagging tracks" "PWD" -n
       beet import --write --autotag --log="$WORK_FOLDER/${NOW}-import.log" "$CD_LABEL/flac-tracks/flac"
       breakpoint "tracks tagged" "PWD" -n
       echo >"$WORK_FOLDER/flac-tracks/.done-tag"
   fi

   export ARTIST=$(ls "$WORK_FOLDER/flac-tracks/flac")
   export ALBUM=$(ls "$WORK_FOLDER/flac-tracks/flac/$ARTIST")
   mkdir -p "$CDS/jellyfin/$ARTIST"
   if [[ ! -L "$CDS/jellyfin/$ARTIST/$ALBUM" ]]; then
       cd "$CDS/jellyfin/$ARTIST"
       breakpoint "Linking disc to jellyfin folder" "PWD CD_LABEL ARTIST ALBUM" -n
       ln -s "../../by-label/$CD_LABEL/flac-tracks/flac/$ARTIST/$ALBUM" "$ALBUM"
       breakpoint "Disc linked to jellyfin folder" "PWD CD_LABEL ARTIST ALBUM" -n
   fi
}

function rip_dvd {
     :
#    # To avoid race condition between Kubuntu's auto DVD mount:
#    existing_mountpoint=$(
#          lsblk --list --noheadings -o name,mountpoint \
#          | awk '$1=="sr0" {print $2}'
#    )
#    [[ "$existing_mountpoint" -ne "$DVD_MOUNTPOINT" ]] && umount $DEVICE
# 
#    # Ensure mountpoint is empty before mounting:
#    [[ -n $(ls -A "$DVD_MOUNTPOINT") ]] && exit 4
#    mount $DEVICE "$DVD_MOUNTPOINT"
# 
#    label="$( grep 'ID_FS_LABEL=' <<< "$udev_output" )"
#    label="${label#*=}"
#    # Example grep output:
#    # > ID_FS_LABEL=SHREK
#    # > ID_FS_LABEL_ENC=SHREK
# 
#    local params=(
#       --mirror
#       --name "$disc_id"
#       --input-dir "$DVD_MOUNTPOINT"
#       --output-dir "$OUTPUT_DVDS/processing"
#       -L "$DVD_LOGDIR"
#       -f # Force overwrite logfile if exists
#    ) ; vobcopy "${params[@]}"
# 
#    # Exits with vobcopy's exit status, prefix with '9'. E.g., '94' for an exit
#    # status of '4' from vobcopy.
#    [[ $? -ne 0 ]] && exit 9$?
# 
#    # Write metadata to files in the DVD directory:
#    #  1. Label may be useful if we fail the name generation below
#    #  2. Output of `lsdvd`
#    #  3. LONGEST_TRACK number was obtained from `lsdvd` in get_dvd_id()
#    echo "$label"         > "${OUTPUT_DVDS}/processing/${disc_id}/label"
#    echo "$dvd_info"      > "${OUTPUT_DVDS}/processing/${disc_id}/dvd-info"
#    echo "$LONGEST_TRACK" > "${OUTPUT_DVDS}/processing/${disc_id}/longest_track"
# 
#    # Move files out of processing/ once completed, to the 'hash' directory. The
#    # name is the unique ID of the DVD, with spaces replaced by underscores.
#    mv "${OUTPUT_DVDS}/processing/${disc_id}"  "${OUTPUT_DVDS}/hash/${disc_id}"
# 
#    # Next, generate a friendly name. First try to use the 'label' from the DVD.
#    # If there's already a path under this name, add an incrementing numerical
#    # suffix until it's unique. E.g., if there's 3 DVDs, for all of whom the
#    # label is 'Pride & Prejudice', they will created as follows:
#    #  1) 'Pride & Prejudice'
#    #  2) 'Pride & Prejudice_2'
#    #  3) 'Pride & Prejudice_3'
# 
#    # Create temporary 'starting path', so we can potentially add the suffixes
#    # below:
#    _starting_friendly_path="${OUTPUT_DVDS}/name/${label}"
# 
#    # Loop until unique:
#    declare -g friendly_path="${_starting_friendly_path}"
#    while [[ -d "$friendly_path" ]] ; do
#       idx=${idx:-2} # <- If no idx yet, start at 2
#       friendly_path="${_starting_friendly_path}/name/${label}_${idx}"
#       ((idx++))
#    done
# 
#    # Link from the unique hashed name to the friendly name
#    ln -sr "${OUTPUT_DVDS}/hash/${disc_id}"  "$friendly_path" 
# 
#    # Log reference from the disc_id to it's friendly path in our data file
#    echo "DVD $disc_id $friendly_path" >> "${DATAFILE}"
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

#     -s | --status)
#           [[ -n $DISPLAY ]] && exec xdg-open "$HTML_FILE" ;;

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
    wait_count=0
    while [[ 10 -ne $wait_count ]]; do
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
    if [[ 10 -eq $wait_count ]]; then
        echo 1>&2 Media can not be seen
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
    if [[ -z "$WORK_FOLDER"] ]]; then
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

debug "Disk read successfully"

#──────────────────────────────( find media type )──────────────────────────────
# Get udev info on cdrom, to be parsed later. (Saves us from making multiple
# `udevadm` calls, they take a bit of time).
udev_output="$( udevadm info -n $DEVICE -q property )"
media_type=$( grep -oE 'ID_CDROM_MEDIA_(CD|DVD)' <<< "$udev_output" )

debug "Type: ${media_type}"
debug "beginning \`case\`"

# TODO: {{{
#       ---
#       I had to rework how this section do. Used to be structured as follows:
#          >>> if already_ripped
#          ...    eject
#          ...    exec xdg-open $FOUND_PATH
#          ... else
#          ...    case cd.type in:
#          ...       CD)  rip_cd
#          ...       DVD) rip_dvd
#          ...       *)   throw UnknownDiscType
#          ...    esac
#          ... esac
#       The new version has a different method to generate IDs depending if is a
#       CD or DVD. Unfortunately that means we need to put it in the case
#       statement. Sufficiently less clean than it was previously.
#       ---
#       }}}
case $media_type in
   ID_CDROM_MEDIA_CD)
         disc_id=$( get_cd_id )
         debug "ID determined to be $disc_id"
         if already_ripped ; then
            umount "$DVD_MOUNTPOINT" 2>/dev/null
            wall "Disc already ripped: $(basename "${FOUND_PATH}")"
            #[[ -n $DISPLAY ]] && exec xdg-open "$FOUND_PATH"
            #notify-send --urgency=critical "Disc already ripped: $(basename "${FOUND_PATH}")"
         else
            rip_cd
         fi ;;

   ID_CDROM_MEDIA_DVD)
         disc_id=$( get_dvd_id )
         debug "ID determined to be $disc_id"
         if already_ripped ; then
            umount "$DVD_MOUNTPOINT" 2>/dev/null
            wall "Disc already ripped: $(basename "${FOUND_PATH}")"
            #[[ -n $DISPLAY ]] && exec xdg-open "$FOUND_PATH"
            #notify-send --urgency=critical "Disc already ripped: $(basename "${FOUND_PATH}")"
         else
            rip_dvd
         fi ;;

   *) exit 1 ;;
esac


# commands that might be useful for getting CD/DVD/BD info:
# blkid DEVICE
#     $ blkid $DEVICE
#     /dev/sr0: UUID="2b1c742700000000" LABEL="SHREK" BLOCK_SIZE="2048" TYPE="udf"
# udevadm info -q property -n DEVICE
# udevadm will spit out a bajillion (or seventy something) properties.
# Some of the particularly interesting/helpful ones are:
#      DEVNAME=/dev/sr0
#      ID_CDROM_MEDIA_CD=1  # if media is a CD
#      ID_CDROM_MEDIA_DVD=1 # if media is a DVD
#      ID_CDROM_MEDIA_???=1 # if media is a BD
#      ID_FS_VOLUME_ID=SHREK
#      ID_FS_UUID=2b1c742700000000
#      ID_FS_UUID_ENC=2b1c742700000000
#      ID_FS_VOLUME_SET_ID=2b1c7427
#      ID_FS_LABEL=SHREK
#      ID_FS_LABEL_ENC=SHREK
#      ID_FS_LOGICAL_VOLUME_ID=SHREK
#      ID_FS_VERSION=1.02
#      ID_FS_TYPE=udf
#      DEVLINKS=/dev/disk/by-path/pci-0000:00:14.0-usb-0:5:1.0-scsi-0:0:0:0 /dev/disk/by-uuid/2b1c742700000000 /dev/disk/by-path/pci-0000:00:14.0-usbv2-0:5:1.0-scsi-0:0:0:0 /dev/disk/by-id/usb-TSSTcorp_CDDVDW_SE-208GB_S16B6YMF800MLA-0:0 /dev/cdrom /dev/disk/by-diskseq/132 /dev/disk/by-label/SHREK
# lsdvd DEVICE
#   - sudo apt install lsdvd 
#   - sudo apt install libdvd-pkg
#   - sudo dpkg-reconfigure libdvd-pkg
# udfinfo DEVICE
#   - sudo apt install udftools
# cd-discid
# cd-info - sudo apt install libcdio-utils

# cdrdao might be good for a "raw" dump of CD data (and TOC).

# MusicBrainz API: https://musicbrainz.org/doc/MusicBrainz_API
# To lookup each track by it's isrc, iswc, or "discid". No idea what the discid is. Is it the MCN? Some other id?
#
# ISWC download: https://www.iswc.org/open-data
#
# IFPI. Not sure if there is a REST API. https://isrc.ifpi.org/search

