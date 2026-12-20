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
   --transcode [LABEL]  Transcode ripped DVDs that are not finished yet
   --jellyfin [LABEL]   Rebuild the jellyfin links and report.md of ripped DVDs
   --choose LABEL ...   Change what was decided about a DVD, see its info/report.md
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
# The volume number (2of4) is not an id. It only tells apart the names of discs
# in a set, as in by-vol/LABEL-2of4.
#
# ~/DVDs/by-label/DVDID:<id>/    the main copy
#     info/                      ids (vars.sh), tool output, report.md
#     log/                       logs
#     bin/                       vobcopy mirror of the disc
#     HandBrake-<REZ>/           transcoded copies, one .mkv per movie or episode
# ~/DVDs/by-<idtype>/<id>        symlinks to the main copy, one folder per id type
#
# ~/DVDs/queue/<REZ>             titles waiting to be transcoded, one file per REZ,
#                                one "label<TAB>title<TAB>seconds" line per title
#
# One transcode runs at a time, in the background. Before each one the queues are
# checked in order: MEDIUM first, then FULL, then LOW.
#
# Subtitles: FULL keeps every language, MEDIUM keeps English only, LOW has none.
# They are separate tracks, never burned in, default or forced. HandBrake misreads
# the times of some discs' picture subtitles, so ffmpeg always copies those from
# bin/ instead. Closed captions come from HandBrake.
#
# ~/DVDs/jellyfin/Movies/TITLE (YEAR)/TITLE (YEAR).mkv         symlinks to the FULL
#     extras/Title NN.mkv                                      copies, following
# ~/DVDs/jellyfin/Shows/TITLE (YEAR)/Season NN/TITLE SnnEnn.mkv  jellyfin's rules
#
# Titles and years are looked up in Wikidata, which is open data. The result is in
# info/media.conf. To correct it use --choose, or edit it and run --jellyfin.
# Links are made by jellyfin_dvd; another player gets its own function like it.
#
# Every title is guessed to be a movie, episode, extra, audio-only or skip, from
# its length and the season in the volume label. Audio-only extras are recognised
# by a frozen picture. A title can also be chosen to be a trailer.
#
#     info/guess.tsv             what rip.sh guessed, and why
#     info/choices.tsv           what the user chose instead. Never overwritten.
#     info/titles.tsv            the titles to transcode, made from those two
#     info/report.md             the decisions, the reasons, any problems, and the
#                                rip.sh --choose commands to decide otherwise
#
# Folders are named <transcoder>-<REZ> so other transcoders can be added later.
# Everything is mkv. Content is H.265; low quality resolutions are AV1.
#
#   FULL:   as high quality as possible. H.265, original audio (AC3 etc.) kept.
#   MEDIUM: target 500MB for a 2 hour movie. 10 bit H.265 at source resolution,
#           letterbox bars cropped, primary audio track only, AAC 128kbps.
#           Raise crf and use preset slow only if that shrinks it significantly.
#   LOW:    target 100MB for a 2 hour movie, for phones. AV1, --maxHeight 360,
#           48kbps Opus, 2 pass average bitrate (-b) instead of crf.
#
DVD_REZ="MEDIUM FULL LOW"   # HandBrake-<REZ> folders to create, most urgent first
DVD_MIN_SECONDS=900         # shorter titles are extras
declare -A DVD_SUBTITLES=([FULL]=all [MEDIUM]=eng)   # languages to keep, per REZ

# Print the mountpoint of $DEVICE, mounting it (without root) if necessary.
function dvd_mountpoint {
    findmnt -nr -o TARGET "$DEVICE" >/dev/null || udisksctl mount -b "$DEVICE" >/dev/null 2>&1
    local mnt="$(findmnt -n -o TARGET "$DEVICE" | head -1)"
    [[ -n "$mnt" ]] && echo "$mnt"
}

# Print number $1 as $2 raw bytes, lowest byte first.
function little_endian {
    local i hex
    for ((i = 0; i < $2; i++)); do
        printf -v hex '\\x%02x' $(( ($1 >> (8 * i)) & 255 ))
        printf "$hex"
    done
}

# Print the CRC64 disc id (Windows IDvdInfo2::GetDiscID) of the DVD mounted at
# $1. File times are part of the hash, so only use it on a disc, not on a copy.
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

# Print the POS (point of sale) code of the DVD at $1, if it has one: 8 bytes in
# the disc header, printed as text if possible, otherwise as hex.
function get_dvd_pos {
    local LC_ALL=C ifo="$1/VIDEO_TS/VIDEO_TS.IFO" hex text
    hex="$(od -An -v -tx1 -j 96 -N 8 "$ifo" | tr -d ' \n')"
    text="$(tail -c +97 "$ifo" | head -c 8 | tr -d '\0' | sed 's/^ *//; s/ *$//')"
    [[ "$hex" =~ ^(00|20|ff)*$ ]] && return
    if [[ "$text" =~ ^[[:graph:]]+$ ]]; then echo "$text"; else echo "$hex"; fi
}

# Print "2of4" for volume 2 of a 4 volume set, or nothing for a single disc.
# Good for telling the discs of a set apart by name. It is not an id.
function get_dvd_volume {
    local b1 b2 b3 b4 volumes volume
    read -r b1 b2 b3 b4 < <(od -An -v -tu1 -j 38 -N 4 "$1/VIDEO_TS/VIDEO_TS.IFO")
    volumes=$((b1 * 256 + b2)) volume=$((b3 * 256 + b4))
    (( volumes > 1 && volumes < 100 && volume >= 1 && volume <= volumes )) && echo "${volume}of${volumes}"
}

# List VIDEO_TS file names and sizes, to compare a copy with its disc.
function list_video_ts {
    find "$1" -maxdepth 1 -type f -printf '%f %s\n' | tr '[:lower:]' '[:upper:]' | sort
}

# Symlink $DVDS/by-<type>/<id> to the main copy. Ids such as volume labels are
# not unique, so if another disc already has the name, add _2, _3, ...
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

# The season number in a volume label such as SHOW_S2_D1, if there is one.
function label_season {
    local name="$(tr '[:upper:]_' '[:lower:] ' <<<"$1")"
    [[ "$name" =~ (^|\ )s(eason)?\ ?([0-9]+) ]] && echo $((10#${BASH_REMATCH[3]}))
}

# Guess what each title is. stdin: title, seconds and any other columns. stdout:
# title, seconds, type, reason and the other columns. All tab separated.
# $1: the season number, if the label has one.
function classify_titles {
    gawk -F'\t' -v OFS='\t' -v min="$DVD_MIN_SECONDS" -v season="$1" '
        { id[NR] = $1; len[NR] = $2; rest = ""; for (i = 3; i <= NF; i++) rest = rest OFS $i; more[NR] = rest }
        function skip(i, reason) { type[i] = "skip"; why[i] = reason }
        END {
            for (i = 1; i <= NR; i++) {
                if (len[i] > len[best]) best = i
                if (len[i] < min) skip(i, "shorter than " min / 60 " minutes")
                else if (len[i] >= 4200 && len[i] in seen) skip(i, "same length as title " seen[len[i]] ", probably the same movie")
                else { seen[len[i]] = id[i]; n++; sum += len[i]; if (len[i] > len[top]) top = i }
            }
            if (!n) { type[best] = ""; n = 1; top = best }
            others = sum - len[top]
            if (n >= 3 && len[top] > others * .95 && len[top] < others * 1.05)
                skip(top, "as long as the other titles together, probably \"play all\"")
            for (i = 1; i <= NR; i++) if (!type[i] && len[i] > len[main]) main = i
            for (i = 1; i <= NR; i++) if (!type[i]) {
                if (len[i] < len[main] * .45) skip(i, "less than half as long as title " id[main])
                else kept++
            }
            # Two titles of similar length, shorter than a movie: episodes.
            for (i = 1; i <= NR; i++) for (j = 1; j < i; j++)
                if (!type[i] && !type[j] && len[i] < 4200 && len[j] < 4200 && len[i] > len[j] * .9 && len[i] < len[j] * 1.1) similar = 1
            for (i = 1; i <= NR; i++) if (!type[i]) {
                if (season != "")                                  { type[i] = "episode"; why[i] = "the volume label has a season number" }
                else if (kept > 1 && (similar || len[main] < 4200)) { type[i] = "episode"; why[i] = "one of " kept " long titles" }
                else if (i == main)                                { type[i] = "movie";   why[i] = "the longest title" }
                else if (len[i] >= 4200)                           { type[i] = "movie";   why[i] = "long enough to be another movie" }
                else                                               { type[i] = "extra";   why[i] = "much shorter than the movie, title " id[main] }
            }
            for (i = 1; i <= NR; i++) print id[i], len[i], type[i], why[i] more[i]
        }'
}

# Print how much of a title, in percent, shows a frozen picture. Looks only at
# key frames of the copy in bin/, so it takes seconds and does not need the disc.
function frozen_percent {
    ffmpeg -hide_banner -nostdin -skip_frame nokey -f dvdvideo -title "$1" -i "$WORK_FOLDER/bin/$DVD_ID" \
        -map 0:v:0 -vf freezedetect=n=-50dB:d=10 -f null - 2>&1 | grep -oE 'freeze_(start|duration): [0-9.]+' \
        | gawk -v seconds="$2" '/start/ { start = $2; open = 1 }  /duration/ { sum += $2; open = 0 }
            END { if (open) sum += seconds - start; print int(100 * sum / seconds) }'
}

# Write info/guess.tsv: title, seconds, type, reason, chapters, audio, subtitles.
function guess_titles {
    local info="$WORK_FOLDER/info" title seconds type why more
    lsdvd -x -Oj "$WORK_FOLDER/bin/$DVD_ID" >"$info/titles.json" 2>/dev/null
    jq -r 'def list: map(.langcode // "?") | join(" ") | if . == "" then "none" else . end;
           .track[] | [.ix, .length, (.chapter // [] | length), (.audio // [] | list), (.subp // [] | list)] | @tsv' \
        "$info/titles.json" | classify_titles "$(label_season "$ID_VOL")" \
        | while IFS=$'\t' read -r title seconds type why more; do
            if [[ "$type" == extra ]] && (( $(frozen_percent "$title" "$seconds") >= 90 )); then
                type=audio-only why="the picture is frozen nearly all the time"
            fi
            printf '%s\t%s\t%s\t%s\t%s\n' "$title" "$seconds" "$type" "$why" "$more"
        done >"$info/guess.new"
    [[ -s "$info/guess.new" ]] || { echo "Can not read the titles of $DVD_LABEL"; return 1; }
    mv "$info/guess.new" "$info/guess.tsv"
    write_titles
}

# Print the titles with any choices applied: title, seconds, type, reason,
# chapters, audio, subtitles, name. The name is "-" unless the user gave one.
function dvd_titles {
    touch "$WORK_FOLDER/info/choices.tsv"
    gawk -F'\t' -v OFS='\t' 'FILENAME == ARGV[1] { type[$1] = $2; name[$1] = $3; next }
        $1 in type { $3 = type[$1]; $4 = "chosen by you" }
        { print $0, ($1 in name && name[$1] != "" ? name[$1] : "-") }' \
        "$WORK_FOLDER/info/choices.tsv" "$WORK_FOLDER/info/guess.tsv"
}

# Write info/titles.tsv, the titles to transcode, from the guesses and choices.
function write_titles {
    dvd_titles | gawk -F'\t' -v OFS='\t' '$3 != "skip" { print $1, $2 }' >"$WORK_FOLDER/info/titles.tsv"
}

# Select a ripped by-label folder: sets WORK_FOLDER, LOGDIR and its ids.
function load_dvd {
    WORK_FOLDER="$DVDS/by-label/$1"
    LOGDIR="$WORK_FOLDER/log"
    [[ -f "$WORK_FOLDER/bin/.done" ]] || { echo "$1: not fully ripped, skipping"; return 1; }
    unset ID_VOL DVD_VOLUME
    source "$WORK_FOLDER/info/vars.sh" || return 1
    [[ -f "$WORK_FOLDER/info/guess.tsv" ]] || guess_titles
}

# Transcode in the background. It takes hours, so nothing should wait for it.
function transcode_in_background {
    echo "Transcoding in background, log: $LOGDIR/transcode.log"
    setsid -f "$TROGDIR/$TROGNAME.sh" --transcode "$1" </dev/null >>"$LOGDIR/transcode.log" 2>&1
}

# Copy the DVD in $DEVICE, then transcode it in the background. The layout, ids
# and resolutions are described at the top of this section.
# Runs incrementally, like rip_cd: each finished stage leaves a .done file.
function rip_dvd {
    if [[ ! -w "$WORK_FOLDER" || ! -r "$INFO/wodim.out" || ! -r "$INFO/udevadm.out" ]]; then
        echo "rip_dvd: $WORK_FOLDER is not a usable work folder"
        eject
        return 1
    fi
    if ! rip_dvd_disc; then
        echo 1>&2 "rip_dvd: FAILED, see $WORK_FOLDER. Reinsert the disc to retry."
        cd "$DVDS"
        eject
        return 1
    fi
    cd "$DVDS"
    eject

    # The rest works from the copy in bin/ and does not need the disc.
    load_dvd "$DVD_LABEL" && write_report "$DVD_LABEL"
    echo "What was decided, and how to change it: $WORK_FOLDER/info/report.md"
    transcode_in_background "$DVD_LABEL"
}

# Everything that needs the disc in the drive.
function rip_dvd_disc {
    local mnt udev="$INFO/udevadm.out"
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
            --output-dir "$WORK_FOLDER/bin" -L "$LOGDIR" </dev/null || { echo "vobcopy failed"; return 1; }
        # Don't trust the exit status alone: every file must be there, full size.
        if ! diff <(list_video_ts "$mnt/VIDEO_TS") <(list_video_ts "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS"); then
            echo "vobcopy output does not match the disc"
            return 1
        fi
        : >"$WORK_FOLDER/bin/.done"
        breakpoint "Copied disc" "WORK_FOLDER" -n
    fi
}

# check_length FILE SECONDS   Is the video about as long as it should be?
function check_length {
    local got="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$1")"
    gawk -v a="$got" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(a > 0 && d <= 5 + b * .02) }' \
        || { echo "$1 is ${got:-0}s long, expected ${2}s"; return 1; }
}

# add_subtitles FILE TITLE SECONDS LANGUAGE|all
# Replace the picture subtitles in an encoded FILE with the ones on the disc.
# HandBrake gets the times of some wrong ("invalid PTS" in its log).
function add_subtitles {
    local file="$1" title="$2" seconds="$3" lang="$4" new="${1%.mkv}.subs.mkv" index codec disc
    local maps=(-map 0:v -map 0:a)
    # Keep other kinds, i.e. closed captions, from HandBrake.
    while IFS=, read -r index codec; do
        [[ "$codec" == dvd_subtitle ]] || maps+=(-map "0:$index")
    done < <(ffprobe -v error -select_streams s -show_entries stream=index,codec_name -of csv=p=0 "$file")
    # The wanted subtitles on the disc, by language.
    disc="$(ffprobe -v error -f dvdvideo -title "$title" -select_streams s -show_entries stream=index:stream_tags=language \
        -of csv=p=0 "$WORK_FOLDER/bin/$DVD_ID" 2>>"$LOGDIR/subtitles.log")" || return 1
    while IFS=, read -r index codec; do
        [[ -n "$index" && ( "$lang" == all || "$codec" == "$lang" ) ]] && maps+=(-map "1:$index")
    done <<<"$disc"

    if nice -n 10 ffmpeg -nostdin -v error -y -i "$file" \
            -f dvdvideo -title "$title" -i "$WORK_FOLDER/bin/$DVD_ID" "${maps[@]}" \
            -c copy -map_metadata 0 -map_chapters 0 -disposition:s 0 "$new" 2>>"$LOGDIR/subtitles.log" \
        && check_length "$new" "$seconds"
    then
        mv "$new" "$file"
    else
        rm -f "$new"
        return 1
    fi
}

# handbrake TITLE SECONDS OUTPUT OPTION...   Encode one title and check it.
function handbrake {
    local title="$1" seconds="$2" out="$3"; shift 3
    nice -n 10 HandBrakeCLI -i "$WORK_FOLDER/bin/$DVD_ID" -t "$title" -f av_mkv --markers \
        --comb-detect --decomb "$@" -o "$out" </dev/null >/dev/null 2>>"$LOGDIR/handbrake.log" || return 1
    # HandBrake can exit 0 after a failed encode, so check the length too.
    check_length "$out" "$seconds"
}

# encode_<REZ> TITLE SECONDS OUTPUT
function encode_FULL {
    handbrake "$@" -e x265_10bit --encoder-preset medium -q 16 --crop-mode none --auto-anamorphic \
        --all-audio -E copy --audio-copy-mask ac3,eac3,dts,mp2 --audio-fallback ac3 --all-subtitles
}

function encode_MEDIUM {
    local opts=(-e x265_10bit --crop-mode auto --auto-anamorphic
                --first-audio -E av_aac -B 128 --mixdown stereo --subtitle-lang-list eng --all-subtitles)
    handbrake "$@" "${opts[@]}" --encoder-preset medium -q 24 || return 1

    # Over target (500MB per 2 hours) by 15%? Try harder, and keep the result
    # only if it is at least 15% smaller.
    local out="$3" small="${3%.mkv}.small.mkv" size new
    size="$(stat -c %s "$out")"
    (( size * 100 > ${2%.*} * 500000000 / 7200 * 115 )) || return 0
    if handbrake "$1" "$2" "$small" "${opts[@]}" --encoder-preset slow -q 28; then
        new="$(stat -c %s "$small")"
        (( new * 100 <= size * 85 )) && mv -f "$small" "$out"
    fi
    rm -f "$small"
}

function encode_LOW {
    # 100MB per 2 hours is 111kbps in all: 48 audio, 60 video, the rest overhead.
    handbrake "$@" -e svt_av1_10bit --encoder-preset 6 -b 60 --multi-pass --maxHeight 360 \
        --crop-mode auto --first-audio -E opus -B 48 --mixdown stereo
}

# The queue is one text file per resolution in $DVDS/queue. Each line is one
# title to encode: label<TAB>title<TAB>seconds. A line stays in its file until
# the encode ends, so an interrupted encode is started again by the next run.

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

# Queue every title of a by-label folder that is not transcoded yet.
function queue_dvd {
    local label="$1" rez title seconds
    load_dvd "$label" || return 1
    for rez in $DVD_REZ; do
        while IFS=$'\t' read -r title seconds; do
            [[ -f "$(transcoded_file "$rez" "$label" "$title")" ]] && continue
            queue_edit add "$rez" "$label"$'\t'"$title"$'\t'"$seconds" || return 1
        done <"$WORK_FOLDER/info/titles.tsv"
    done
}

# Print where a transcoded title goes: transcoded_file REZ LABEL TITLE
function transcoded_file {
    printf '%s/by-label/%s/HandBrake-%s/%s-t%02d.mkv\n' "$DVDS" "$2" "$1" "$2" "$3"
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
    # A subtitle problem is not worth repeating hours of encoding for. Leave a
    # marker for the report instead.
    bad_subs="$WORK_FOLDER/info/bad-subtitles-$rez-$title"
    rm -f "$bad_subs"
    if [[ -n "${DVD_SUBTITLES[$rez]}" ]] && ! add_subtitles "$partial" "$title" "$seconds" "${DVD_SUBTITLES[$rez]}"; then
        echo "WARNING: subtitles may be wrong in $out, see $LOGDIR/subtitles.log"
        : >"$bad_subs"
    fi
    mv "$partial" "$out" || return 1
    [[ "$rez" != FULL ]] || jellyfin_dvd "$label" || true
}

# Queue the given labels, or everything unfinished, then work through the
# queues. Failed titles leave the queue; run --transcode to try them again.
function transcode_dvds {
    local label job rez title seconds rv=0
    mkdir -p "$DVDS/queue"
    [[ $# -eq 0 ]] && set -- $(cd "$DVDS/by-label" && ls)
    for label; do queue_dvd "$label" || rv=1; done
    command -v HandBrakeCLI >/dev/null || { echo "Missing HandBrakeCLI: sudo apt install handbrake-cli"; return 1; }

    # One at a time. Wait for the lock rather than give up: the process that
    # has it may already have seen empty queues and be about to exit.
    exec 9>"$DVDS/queue/.transcode.lock"
    flock 9
    while job="$(next_job)"; do
        IFS=$'\t' read -r rez label title seconds <<<"$job"
        transcode_title "$rez" "$label" "$title" "$seconds" || rv=1
        queue_edit remove "$rez" "${job#*$'\t'}" || return 1
        write_report "$label"
    done
    return $rv
}


#────────────────────────────────( jellyfin )──────────────────────────────────

# lookup_title NAME   Search Wikidata for movies and shows. Prints lines of
# kind<TAB>title<TAB>year<TAB>minutes[,minutes...]<TAB>imdb id, best match first.
function lookup_title {
    local name="${1//[^[:alnum:] ]/ }" json
    json="$(curl -sSf -m 60 -A 'media-magic/1.0 (DVD ripping script)' -H 'Accept: application/sparql-results+json' \
        https://query.wikidata.org/sparql --data-urlencode query@- <<SPARQL
SELECT ?item ?itemLabel ?kind (MIN(YEAR(?date)) AS ?year) (GROUP_CONCAT(DISTINCT ?length; separator=",") AS ?minutes)
       (SAMPLE(?imdb) AS ?imdbid) (MIN(?order) AS ?rank) WHERE {
  SERVICE wikibase:mwapi {
    bd:serviceParam wikibase:endpoint "www.wikidata.org"; wikibase:api "EntitySearch";
                    mwapi:search "$name"; mwapi:language "en"; mwapi:limit "30".
    ?item wikibase:apiOutputItem mwapi:item. ?order wikibase:apiOrdinal true.
  }
  { ?item wdt:P31/wdt:P279* wd:Q11424.   BIND("movie" AS ?kind) } UNION
  { ?item wdt:P31/wdt:P279* wd:Q5398426. BIND("show"  AS ?kind) }
  OPTIONAL { ?item wdt:P577|wdt:P580 ?date }  OPTIONAL { ?item wdt:P2047 ?length }
  OPTIONAL { ?item wdt:P345 ?imdb }
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en,mul". }
} GROUP BY ?item ?itemLabel ?kind ORDER BY ?rank
SPARQL
    )" || return 1
    jq -r '.results.bindings[] | [.kind, .itemLabel, .year, .minutes, .imdbid | .value // ""] | @tsv' <<<"$json"
}

# Guess what a disc is from its volume label, title lengths and Wikidata, and
# write info/media.conf. A match is used only if it has the same name and, for
# movies, about the same length, and no other match comes close. Otherwise the
# candidates are listed in media.conf for a human to choose from.
function create_media_conf {
    local conf="$1" name kind=movie season first= longest found match title year imdb why
    name="$(tr '[:upper:]_' '[:lower:] ' <<<"${2:-$ID_VOL}")"
    season="$(label_season "$ID_VOL")"
    [[ "${ID_VOL,,}" =~ [_\ 0-9]d(is[ck])?[_\ ]?0*1$ ]] && first=1
    name="$(sed -E 's/ (s(eason)?|d(is[ck])?) ?[0-9]+.*$//; s/ (ws|fs|16x9|4x3|widescreen|dvd)( |$)/\2/g' <<<"$name")"
    longest="$(gawk '$2 > m { m = $2 } END { print int(m) }' "$WORK_FOLDER/info/titles.tsv")"
    dvd_titles | cut -f3 | grep -qx episode && kind=show

    if [[ -n "${name// }" ]]; then
        found="$(lookup_title "$name")" || { echo "Title lookup failed, try again later: rip.sh --jellyfin $DVD_LABEL"; return 1; }
    fi
    match="$(gawk -F'\t' -v name="$name" -v kind="$kind" -v minutes=$(((longest + 30) / 60)) '
        function plain(s) { s = tolower(s); gsub(/&/, "and", s); gsub(/[^[:alnum:]]/, "", s); return s }
        # How far a length is from the main title: the smallest difference, in minutes.
        function off_by(list,   i, n, a, d, best) {
            best = 999; n = split(list, a, ",")
            for (i = 1; i <= n; i++) { d = a[i] - minutes; if (d < 0) d = -d; if (d < best) best = d }
            return best
        }
        $1 == kind && plain($2) == plain(name) {
            d = kind == "show" ? 0 : off_by($4)
            if (d > 4 && d > minutes * .05) next
            if (!n++ || d < best) { second = n > 1 ? best : 999; best = d; line = $0 }
            else if (d < second) second = d
        }
        END { if (n && second - best >= 3) print line }' <<<"$found")"
    # Not read with IFS=tab, which would merge empty fields.
    title="$(cut -f2 <<<"$match")" year="$(cut -f3 <<<"$match")" imdb="$(cut -f5 <<<"$match")"
    why="the only close match for \"$name\""
    [[ -z "$match" ]] && title="$(sed -E 's/\b(.)/\u\1/g' <<<"$name")"
    [[ -z "$match" ]] && why="guessed from the name \"$name\", without a clear match"
    {
        echo "# What this disc is. Edit it, then run: rip.sh --jellyfin $DVD_LABEL"
        [[ -z "$match" ]] && echo "# NOT SURE: no single match was found, please check."
        echo "KIND=$kind            # movie or show"
        echo "TITLE=${title@Q}"
        echo "YEAR=${year@Q}"
        echo "IMDB=${imdb@Q}"
        echo "WHY=${why@Q}"
        echo "# Shows only. Episodes are numbered in title order."
        echo "SEASON=$season"
        echo "FIRST_EPISODE=$first"
        [[ -n "$found" ]] && printf '\n# Found in Wikidata: kind, title, year, minutes, imdb id\n' && sed 's/^/#   /' <<<"$found"
    } >"$conf"
    return 0
}

# Link one file into the jellyfin folder: link_jellyfin TARGET LINK
function link_jellyfin {
    [[ -f "$1" ]] || return 0   # not transcoded yet
    if [[ -e "$2" || -L "$2" ]]; then
        echo "Not linked, another disc already has: $2"
        return 1
    fi
    mkdir -p "${2%/*}" && ln -sr "$1" "$2"
}

# Create the jellyfin links of one by-label folder, replacing its earlier ones.
function jellyfin_dvd {
    local label="$1" conf title seconds type why chapters audio subs given main rv=0 dir base name n=0
    local KIND= TITLE= YEAR= IMDB= SEASON= FIRST_EPISODE=
    load_dvd "$label" || return 1
    conf="$WORK_FOLDER/info/media.conf"
    [[ -f "$conf" ]] || create_media_conf "$conf" || return 1
    source "$conf"

    mkdir -p "$DVDS/jellyfin/Movies" "$DVDS/jellyfin/Shows"
    find "$DVDS/jellyfin" -type l -lname "*/by-label/$label/*" -delete
    find "$DVDS/jellyfin" -mindepth 2 -type d -empty -delete
    if [[ -z "$TITLE" || ( "$KIND" == show && ( -z "$SEASON" || -z "$FIRST_EPISODE" ) ) ]]; then
        echo "Jellyfin needs more details, see $WORK_FOLDER/info/report.md"
        return 1
    fi
    grep -q '^# NOT SURE' "$conf" && echo "Not sure about the title, see $WORK_FOLDER/info/report.md"

    TITLE="$(tr -d '\\/:*?"<>|' <<<"$TITLE")"
    name="$TITLE${YEAR:+ ($YEAR)}"
    if [[ "$KIND" == show ]]; then
        dir="$DVDS/jellyfin/Shows/$name/$(printf 'Season %02d' "$((10#$SEASON))")"
    else
        dir="$DVDS/jellyfin/Movies/$name"
    fi
    main="$(dvd_titles | gawk -F'\t' '$3 ~ /^(movie|episode)$/ && $2 > max { max = $2; main = $1 } END { print main }')"
    while IFS=$'\t' read -r title seconds type why chapters audio subs given; do
        # The kind of disc decides whether a main title is a movie or an episode.
        [[ "$type" == movie && "$KIND" == show ]] && type=episode
        [[ "$type" == episode && "$KIND" != show ]] && type=movie
        case "$type" in
            skip)       continue ;;
            episode)    base="$dir/$(printf '%s S%02dE%02d' "$TITLE" "$((10#$SEASON))" "$((10#$FIRST_EPISODE + n))")"
                        (( ++n )) ;;
            movie)      base="$dir/extras/$(printf 'Movie %02d' "$title")"
                        [[ "$title" == "$main" ]] && base="$dir/$name" ;;
            trailer)    base="$dir/trailers/$(printf 'Trailer %02d' "$title")" ;;
            audio-only) base="$dir/extras/$(printf 'Audio only %02d' "$title")" ;;
            *)          base="$dir/extras/$(printf 'Extra %02d' "$title")" ;;
        esac
        [[ "$given" != - && "$base" == */@(extras|trailers)/* ]] && base="${base%/*}/$given"
        link_jellyfin "$(transcoded_file FULL "$label" "$title")" "$base.mkv" || rv=1
    done < <(dvd_titles)
    return $rv
}

# Link the given labels, or every ripped DVD, into the jellyfin folder.
function jellyfin_dvds {
    local label rv=0
    [[ $# -eq 0 ]] && set -- $(cd "$DVDS/by-label" && ls)
    for label; do
        jellyfin_dvd "$label" || rv=1
        write_report "$label"
    done
    return $rv
}

#─────────────────────────────( report and choices )──────────────────────────

# Write info/report.md: what was decided about a disc and why, any problems, and
# the commands to decide otherwise.
function write_report {
    local label="$1" me="$TROGDIR/$TROGNAME.sh --choose $1" conf report problems= ready= rez file state line n=0
    local title seconds type why chapters audio subs given kind name year minutes imdb
    local KIND= TITLE= YEAR= IMDB= SEASON= FIRST_EPISODE= WHY=
    load_dvd "$label" >/dev/null || return 1
    conf="$WORK_FOLDER/info/media.conf"
    report="$WORK_FOLDER/info/report.md"
    [[ -f "$conf" ]] && source "$conf"
    [[ -n "$TITLE" && ( "$KIND" != show || ( -n "$SEASON" && -n "$FIRST_EPISODE" ) ) ]] && ready=1
    {
        printf '# %s\n\n' "${ID_VOL:-$label}${DVD_VOLUME:+, volume $DVD_VOLUME}"
        printf 'Written %s. Rewritten after every change, so do not edit it.\n\n' "$(date '+%F %T')"

        echo '## What it is'
        echo
        if [[ ! -f "$conf" ]]; then
            echo 'Not looked up yet. To do it now:'
            printf '\n    %s\n' "$TROGDIR/$TROGNAME.sh --jellyfin $label"
        else
            echo "**${TITLE:-Unknown}${YEAR:+ ($YEAR)}**, a ${KIND}${SEASON:+, season $SEASON}${FIRST_EPISODE:+, from episode $FIRST_EPISODE}."
            echo "Why: ${WHY:-found in Wikidata}."
            if grep -q '^#   ' "$conf"; then
                printf '\nWikidata found these. To use another one:\n\n'
                while IFS= read -r line; do
                    IFS=$'\x1f' read -r kind name year minutes imdb <<<"${line//$'\t'/$'\x1f'}"
                    printf '    %s match %d    # %s: %s (%s)%s\n' "$me" "$((++n))" "$kind" "$name" "${year:-?}" "${minutes:+, $minutes min}"
                done < <(sed -n 's/^#   //p' "$conf")
            fi
            printf '\nTo search for another name, or set the details of a show:\n\n'
            printf '    %s search "NAME"\n    %s season 1\n    %s first-episode 1\n' "$me" "$me" "$me"
        fi

        printf '\n## Titles\n\n'
        echo 'A title can be a movie, episode, extra, audio-only, trailer or skip. Extras and'
        printf 'trailers can have a name:\n\n    %s title 2 extra "Making of"\n' "$me"
        while IFS=$'\t' read -r title seconds type why chapters audio subs given; do
            printf '\n### Title %s: %s%s\n\n' "$title" "$type" "$([[ "$given" != - ]] && echo ", \"$given\"")"
            echo "- Why: $why"
            printf -- '- Length %d:%02d:%02d, chapters: %s, audio: %s, subtitles: %s\n' \
                $((${seconds%.*} / 3600)) $((${seconds%.*} / 60 % 60)) $((${seconds%.*} % 60)) "$chapters" "$audio" "$subs"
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
                else
                    state="missing"
                    problems+="- Title $title has no $rez copy. If it failed, log/handbrake.log says why. To try again:"$'\n\n'"    $TROGDIR/$TROGNAME.sh --transcode $label"$'\n\n'
                fi
                echo "- $rez: $state"
                [[ -f "$file" && -f "$WORK_FOLDER/info/bad-subtitles-$rez-$title" ]] \
                    && problems+="- Subtitles may be wrong in the $rez copy of title $title, see log/subtitles.log. To transcode it again:"$'\n\n'"    rm '$file'; $TROGDIR/$TROGNAME.sh --transcode $label"$'\n\n'
                [[ -n "$ready" && "$rez" == FULL && -f "$file" && -z "$(find "$DVDS/jellyfin" -type l -lname "*/${file##*/}" 2>/dev/null)" ]] \
                    && problems+="- Title $title is not in the jellyfin folder. Another disc may already have its name. Fix that, then:"$'\n\n'"    $TROGDIR/$TROGNAME.sh --jellyfin $label"$'\n\n'
            done
            printf '\n    %s title %s skip\n' "$me" "$title"
            [[ "$type" == extra || "$type" == audio-only ]] || printf '    %s title %s extra\n' "$me" "$title"
            [[ "$type" == movie   ]] || printf '    %s title %s movie\n'   "$me" "$title"
            [[ "$type" == episode ]] || printf '    %s title %s episode\n' "$me" "$title"
        done < <(dvd_titles)

        [[ -f "$conf" ]] && grep -q '^# NOT SURE' "$conf" && problems="- Not sure what this disc is. Please check it under \"What it is\"."$'\n'"$problems"
        [[ -z "$TITLE" ]] && problems="- The title is unknown. See \"What it is\"."$'\n'"$problems"
        [[ "$KIND" == show && ( -z "$SEASON" || -z "$FIRST_EPISODE" ) ]] \
            && problems="- The season or first episode is unknown. Set it under \"What it is\"."$'\n'"$problems"
        printf '\n## Problems\n\n%s\n' "${problems:-None.}"
    } >"$report.$$" && mv "$report.$$" "$report"
}

# Change a setting in media.conf: set_media KEY VALUE
function set_media {
    local conf="$WORK_FOLDER/info/media.conf"
    key="$1" line="$1=${2@Q}" gawk 'index($0, ENVIRON["key"] "=") == 1 { print ENVIRON["line"]; done = 1; next }
        { print } END { if (!done) print ENVIRON["line"] }' "$conf" >"$conf.new" && mv "$conf.new" "$conf"
}

# Change what was decided about a disc. The commands are in its report.md.
function choose_dvd {
    local label="$1" what="$2" value="$3" type="$4" name="$5" info conf line rez seconds file
    load_dvd "$label" || return 1
    info="$WORK_FOLDER/info" conf="$WORK_FOLDER/info/media.conf"
    if [[ "$what" != search && ! -f "$conf" ]]; then create_media_conf "$conf" || return 1; fi
    case "$what" in
        title)
            seconds="$(gawk -F'\t' -v t="$value" '$1 "" == t { print $2 }' "$info/guess.tsv")"
            [[ -n "$seconds" ]] || { echo "There is no title $value"; return 1; }
            [[ "$type" == @(movie|episode|extra|audio-only|trailer|skip) ]] \
                || { echo "Not a type: $type. Use movie, episode, extra, audio-only, trailer or skip."; return 1; }
            name="$(tr -d '\\/:*?"<>|\t\n' <<<"$name")"
            { gawk -F'\t' -v t="$value" '$1 "" != t' "$info/choices.tsv"; printf '%s\t%s\t%s\n' "$value" "$type" "$name"; } \
                >"$info/choices.new" && mv "$info/choices.new" "$info/choices.tsv" || return 1
            write_titles
            [[ "$type" == movie   ]] && set_media KIND movie
            [[ "$type" == episode ]] && set_media KIND show
            if [[ "$type" == skip ]]; then
                for rez in $DVD_REZ; do
                    [[ -d "$DVDS/queue" ]] && queue_edit remove "$rez" "$label"$'\t'"$value"$'\t'"$seconds"
                    file="$(transcoded_file "$rez" "$label" "$value")"
                    [[ -f "$file" ]] && echo "No longer needed, delete it if you like: $file"
                done
            else
                for rez in $DVD_REZ; do
                    [[ -f "$(transcoded_file "$rez" "$label" "$value")" ]] || { transcode_in_background "$label"; break; }
                done
            fi ;;
        match)
            [[ "$value" =~ ^[0-9]+$ ]] && line="$(sed -n 's/^#   //p' "$conf" | sed -n "$((10#$value))p")"
            [[ -n "$line" ]] || { echo "There is no match $value"; return 1; }
            set_media KIND  "$(cut -f1 <<<"$line")"
            set_media TITLE "$(cut -f2 <<<"$line")"
            set_media YEAR  "$(cut -f3 <<<"$line")"
            set_media IMDB  "$(cut -f5 <<<"$line")"
            set_media WHY   "chosen by you"
            sed -i '/^# NOT SURE/d' "$conf" ;;
        search)
            [[ -n "$value" ]] || { echo "What should I search for?"; return 1; }
            create_media_conf "$conf" "$value" || return 1 ;;
        season|first-episode)
            [[ "$value" =~ ^[0-9]+$ ]] || { echo "Not a number: $value"; return 1; }
            if [[ "$what" == season ]]; then set_media SEASON "$value"; else set_media FIRST_EPISODE "$value"; fi ;;
        *)  echo "Usage: $TROGNAME.sh --choose LABEL title N TYPE [NAME] | match N | search NAME | season N | first-episode N"
            return 1 ;;
    esac
    jellyfin_dvds "$label"
    echo "Done. See $info/report.md"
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

      --transcode)
            shift
            transcode_dvds "$@"
            exit $? ;;

      --jellyfin)
            shift
            jellyfin_dvds "$@"
            exit $? ;;

      --choose)
            shift
            choose_dvd "$@"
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

