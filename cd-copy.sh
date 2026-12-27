#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# cd-copy.sh: ripping CDs, and everything else about CDs for now.
# Sourced by rip.sh. It only defines settings and functions: sourcing it starts
# nothing.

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
