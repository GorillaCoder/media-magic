#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# rip-utils.sh: settings, the config file, and drive logic for any kind of disc.
# Sourced by rip.sh. It only defines settings and functions: sourcing it starts
# nothing.

_debug=true

# Set only if not set already, so that a test (or a caller) can point them elsewhere.
export CDS="${CDS:-$HOME/CDs}"
export DVDS="${DVDS:-$HOME/DVDs}"
declare -A media_paths=(cd "$CDS" dvd "$DVDS")

#───────────────────────────────────────────────────( config folders )─────────────────────────────────────────────────────

CONFIG_FILE="${CONFIG_FILE:-$HOME/.config/media-magic/config}"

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

# Does udev see a disc in $DEVICE?
function disc_present {
    udevadm info -n "$DEVICE" -q property 2>/dev/null | grep -q '^ID_CDROM_MEDIA=1'
}

# Print something that identifies the disc really in the drive: its size and a
# hash of its volume descriptors, read from the disc itself and not from a cache.
function disc_fingerprint {
    (
        set -o pipefail
        cat "/sys/block/${DEVICE##*/}/size" \
            && "$DD" if="$DEVICE" bs=2048 skip=16 count=48 iflag=direct 2>/dev/null | md5sum
    )
}

# Eject the disc. If that fails, wait until it is taken out by hand, so that the
# same disc is not tried over and over.
function eject_dvd {
    eject "$DEVICE" && return
    echo "Can not eject $DEVICE, something is using it. Please take the disc out."
    while disc_present; do sleep 5; done
}
