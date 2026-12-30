#!/bin/bash
#
# dvd-jellyfin.sh: the Jellyfin folders of links to the transcoded DVDs.
# An include file that only defines settings and functions, and is not itself executed.

#────────────────────────────────( jellyfin )──────────────────────────────────

# Link one file into the jellyfin folder: link_jellyfin TARGET LINK
function link_jellyfin {
    [[ -f "$1" ]] || return 0   # not transcoded yet
    if [[ -e "$2" || -L "$2" ]]; then
        echo "Not linked, another disc already has: $2"
        return 1
    fi
    mkdir -p "${2%/*}" && ln -sr "$1" "$2"
}

# Print the folders of links to the copies of a REZ: jellyfin_folders REZ
function jellyfin_folders {
    local folder
    for folder in "${!DVD_JELLYFIN[@]}"; do
        [[ "${DVD_JELLYFIN[$folder]}" == "$1" ]] && echo "$DVDS/$folder"
    done
}

# Print a name without the characters that file systems or jellyfin dislike.
function file_name {
    tr -d '\\/:*?"<>|\t\n' <<<"$1" | sed -E 's/^[. ]+//; s/[. ]+$//'
}

# Get the episode names of a show from TVmaze: season, episode, name. Prints the file they are in.
function episode_names {
    local file="$WORK_FOLDER/info/episodes-$1.tsv" json
    [[ "$1" =~ ^tt[0-9]+$ ]] || return 1
    if [[ ! -s "$file" ]]; then
        json="$(curl -sSfL -m 60 -A "$AGENT" "https://api.tvmaze.com/lookup/shows?imdb=$1")" \
            && json="$(curl -sSfL -m 60 -A "$AGENT" "https://api.tvmaze.com/shows/$(jq .id <<<"$json")/episodes")" \
            && jq -r '.[] | [.season, .number, .name] | @tsv' <<<"$json" >"$file.new" && mv "$file.new" "$file" \
            || return 1
    fi
    echo "$file"
}

# Create the jellyfin links of one by-label folder, replacing its earlier ones. The names are worked out under
# $DVDS/jellyfin, then made in each folder of DVD_JELLYFIN, linking to the copies of its REZ.
function jellyfin_dvd {
    local label="$1" conf title seconds type why chapters audio subs given main rv=0 dir base name n=0 nn
    local episode folder imdb names numbers season work year
    # These hide the ones rip.sh may have set: media.conf sets them for this disc.
    local DISCDB FIRST_EPISODE IMDB KIND MAIN PART SEASON TITLE YEAR
    local -A known_episode=() known_movie=() known_name=() used=()
    load_dvd "$label" || return 1
    conf="$WORK_FOLDER/info/media.conf"
    [[ -f "$conf" ]] || create_media_conf "$conf" || return 1
    source "$conf"

    for folder in "${!DVD_JELLYFIN[@]}"; do
        mkdir -p "$DVDS/$folder/Movies" "$DVDS/$folder/Shows"
    done
    while IFS=$'\t' read -r link _; do
        [[ -n "${DVD_JELLYFIN[${link%%/*}]}" ]] && rm -f -- "$DVDS/$link"
    done < <(dvd_links "$label")
    for folder in "${!DVD_JELLYFIN[@]}"; do
        find "$DVDS/$folder" -mindepth 2 -type d -empty -delete
    done
    if [[ -z "$TITLE" || ( "$KIND" == show && ( -z "$SEASON" || -z "$FIRST_EPISODE" ) ) ]]; then
        echo "Jellyfin needs more details, see $WORK_FOLDER/info/report.md"
        return 1
    fi
    grep -q '^# NOT SURE' "$conf" && echo "Not sure about the title, see $WORK_FOLDER/info/report.md"

    if [[ -n "$DISCDB" ]]; then
        while IFS=$'\t' read -r title seconds type season episode work year imdb name; do
            [[ "$name" != - ]] && known_name[$title]="$(file_name "$name")"
            [[ "$type" == movie ]] && known_movie[$title]="$(file_name "$work")$([[ "$year" != - ]] && echo " ($year)")"
            [[ "$type" == episode && "$season" =~ ^[0-9]+$ && "$episode" == *[0-9]* ]] \
                && known_episode[$title]="$season $episode"
        done <"$WORK_FOLDER/info/known.tsv"
    elif [[ "$KIND" == show && -n "$IMDB" ]]; then
        names="$(episode_names "$IMDB")" || echo "TVmaze has no episode names for $TITLE, or could not be reached"
    fi

    TITLE="$(file_name "$TITLE")"
    name="$TITLE${YEAR:+ ($YEAR)}"
    if [[ "$KIND" == show ]]; then
        dir="$DVDS/jellyfin/Shows/$name/$(printf 'Season %02d' "$((10#$SEASON))")"
    else
        dir="$DVDS/jellyfin/Movies/$name"
    fi
    # A movie on several discs: the extras of each part are numbered apart, as
    # Extra 2-01, so they do not get the names of the extras of another disc.
    nn='%02d'
    [[ "$KIND" != show && -n "$PART" ]] && nn="$((10#$PART))-%02d"
    main="$(dvd_titles | gawk -F'\t' -v given="$MAIN" '$3 ~ /^(movie|episode)$/ {
        if (given != "" && $1 == given) found = 1
        if ($2 > max) { max = $2; main = $1 } } END { print found ? given : main }')"
    while IFS=$'\t' read -r title seconds type why chapters audio subs given; do
        # The kind of disc decides whether a main title is a movie or an episode.
        if [[ -z "$DISCDB" ]]; then
            [[ "$type" == movie && "$KIND" == show ]] && type=episode
            [[ "$type" == episode && "$KIND" != show ]] && type=movie
        fi
        case "$type" in
            # Trailers are not transcoded, and a copy made before is not linked.
            skip|trailer) continue ;;
            episode)
                if [[ -n "$DISCDB" ]]; then
                    season="${known_episode[$title]%% *}" work="${known_name[$title]}"
                    numbers=($(grep -oE '[0-9]+' <<<"${known_episode[$title]#* }"))
                else
                    season="$SEASON" numbers=($((10#$FIRST_EPISODE + n)))
                    work="$(gawk -F'\t' -v s="$((10#$SEASON))" -v e="${numbers[0]}" \
                        '$1 == s && $2 == e { print $3 }' "${names:-/dev/null}")"
                    work="$(file_name "$work")"
                    (( ++n ))
                fi
                if [[ -z "$season" ]]; then
                    base="$dir/extras/$(printf 'Unknown episode %02d' "$title")"
                else
                    base="$DVDS/jellyfin/Shows/$name/$(printf 'Season %02d/%s S%02dE%02d' \
                        "$((10#$season))" "$TITLE" "$((10#$season))" "$((10#${numbers[0]}))")"
                    # A double episode, such as 1-2.
                    [[ ${#numbers[@]} -gt 1 ]] && base+="$(printf -- '-E%02d' "$((10#${numbers[-1]}))")"
                    base+="${work:+ $work}"
                fi ;;
            movie)
                work="${known_movie[$title]}"
                [[ "$title" == "$main" ]] && work="$name"
                [[ "$given" != - ]] && work="$(file_name "$given")"
                # Another movie without a name, or another version of one.
                base="${dir%/Season *}/extras/$(printf "Movie $nn" "$title")"
                if [[ -n "$work" && -z "${used[$work]}" ]]; then
                    base="$DVDS/jellyfin/Movies/$work/$work" used[$work]=1
                    # One part of a movie on several discs. Jellyfin plays the parts in order.
                    [[ "$title" == "$main" && -n "$PART" && "$work" == "$name" ]] && base+=" - part$((10#$PART))"
                fi ;;
            audio-only) base="$dir/extras/$(printf "Audio only $nn" "$title")" ;;
            *)          base="$dir/extras/$(printf "Extra $nn" "$title")" ;;
        esac
        if [[ "$type" != @(movie|episode) ]]; then
            [[ "$given" == - && -n "${known_name[$title]}" ]] && given="${known_name[$title]}"
            [[ "$given" != - && -z "${used[$given]}" ]] && base="${base%/*}/$given" used[$given]=1
        fi
        for folder in "${!DVD_JELLYFIN[@]}"; do
            link_jellyfin "$(transcoded_file "${DVD_JELLYFIN[$folder]}" "$label" "$title")" \
                "$DVDS/$folder/${base#"$DVDS/jellyfin/"}.mkv" || rv=1
        done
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

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
