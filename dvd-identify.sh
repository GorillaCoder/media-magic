#!/bin/bash
#
# dvd-identify.sh: what a DVD holds: databases, title guesses, menus, media.conf, --choose.
# An include file that only defines settings and functions, and is not itself executed.

# The season number in a volume label such as SHOW_S2_D1, if there is one.
function label_season {
    local name="$(tr '[:upper:]_' '[:lower:] ' <<<"$1")"
    [[ "$name" =~ (^|\ )s(eason)?\ ?([0-9]+) ]] && echo $((10#${BASH_REMATCH[3]}))
}

# Guess what each title is. stdin: title, seconds and any other columns. stdout:
# title, seconds, type, reason and the other columns. All tab separated.
# $1: the season number, if the label has one.
function classify_titles {
    reason="$4" gawk -F'\t' -v OFS='\t' -v min="$DVD_MIN_SECONDS" -v season="$1" -v kind="$2" -v minutes="$3" '
        { id[NR] = $1; len[NR] = $2; rest = ""; for (i = 3; i <= NF; i++) rest = rest OFS $i; more[NR] = rest }
        # How far a title is from the length of the movie, in minutes.
        function off(i,   a, n, j, d, best) {
            best = 999; n = split(minutes, a, ",")
            for (j = 1; j <= n; j++) { d = len[i] / 60 - a[j]; if (d < 0) d = -d; if (d < best) best = d }
            return best
        }
        function set(i, t, reason) { type[i] = t; why[i] = reason }
        function skip(i, reason) { set(i, "skip", reason) }
        END {
            for (i = 1; i <= NR; i++) {
                if (len[i] > len[best]) best = i
                if (len[i] < min) skip(i, "shorter than " min / 60 " minutes")
                else if (len[i] >= 4200 && len[i] in seen)
                    skip(i, "same length as title " seen[len[i]] ", probably the same movie")
                else { seen[len[i]] = id[i]; n++; sum += len[i]; if (len[i] > len[top]) top = i }
            }
            if (!n) { type[best] = ""; n = 1; top = best }
            others = sum - len[top]
            if (n >= 3 && len[top] > others * .95 && len[top] < others * 1.05)
                skip(top, "as long as the other titles together, probably \"play all\"")
            for (i = 1; i <= NR; i++) if (!type[i] && len[i] > len[main]) main = i
            if (kind == "movie") for (i = 1; i <= NR; i++) if (!type[i] && off(i) < off(main)) main = i
            for (i = 1; i <= NR; i++) if (!type[i]) {
                if (len[i] < len[main] * .45) skip(i, "less than half as long as title " id[main])
                else kept++
            }
            # Two titles of similar length, shorter than a movie: episodes.
            for (i = 1; i <= NR; i++) for (j = 1; j < i; j++)
                if (!type[i] && !type[j] && len[i] < 4200 && len[j] < 4200 &&
                    len[i] > len[j] * .9 && len[i] < len[j] * 1.1) similar = 1
            for (i = 1; i <= NR; i++) if (!type[i]) {
                if (season != "")                       set(i, "episode", "the volume label has a season number")
                else if (kind == "show")                set(i, "episode", ENVIRON["reason"])
                else if (kind == "movie" && i == main)  set(i, "movie", ENVIRON["reason"])
                else if (kind == "" && kept > 1 && (similar || len[main] < 4200))
                                                        set(i, "episode", "one of " kept " long titles")
                else if (i == main)                     set(i, "movie", "the longest title")
                else if (len[i] >= 4200)                set(i, "movie", "long enough to be another movie")
                else                                    set(i, "extra", "much shorter than the movie, title " id[main])
            }
            for (i = 1; i <= NR; i++) print id[i], len[i], type[i], why[i] more[i]
        }'
}

# Print how much of a title, in percent, shows a frozen picture. Looks only at key frames of the copy in bin/, so it
# takes seconds and does not need the disc.
function frozen_percent {
    ffmpeg -hide_banner -nostdin -skip_frame nokey -f dvdvideo -title "$1" -i "$WORK_FOLDER/bin/$DVD_ID" \
        -map 0:v:0 -vf freezedetect=n=-50dB:d=10 -f null - 2>&1 | grep -oE 'freeze_(start|duration): [0-9.]+' \
        | gawk -v seconds="$2" '/start/ { start = $2; open = 1 }  /duration/ { sum += $2; open = 0 }
            END { if (open) sum += seconds - start; print int(100 * sum / seconds) }'
}

# Print a volume label as a name to search for, or nothing if it says nothing.
function label_name {
    tr '[:upper:]_' '[:lower:] ' <<<"$1" \
        | sed -E 's/ (s(eason)?|d(is[ck])?) ?[0-9]+.*$//; s/ (ws|fs|16x9|4x3|widescreen|dvd)( |$)/\2/g
                  s/^(dvd|video|dvd ?video|dvd ?volume|movie|untitled|dis[ck] ?[0-9]*) *$//'
}

# gawk function: a name without case, punctuation and, if loose, The, A or An.
PLAIN='function plain(s, loose) {
    s = tolower(s); if (loose) sub(/^(the|an?) /, "", s)
    gsub(/&/, "and", s); gsub(/[^[:alnum:]]/, "", s); return s
}'
AGENT='media-magic/1.0 (DVD ripping script)'

# Note that a database could not be reached: unreachable NAME. lookup_dvd sets
# UNREACHABLE to the file to note it in, for report.md.
function unreachable {
    echo 1>&2 "$1 could not be searched"
    [[ -n "$UNREACHABLE" ]] && echo "$1" >>"$UNREACHABLE"
    return 0
}

# Look a disc up by its DVDMD5 in TheDiscDb, which is open data. Prints what each title holds: title, seconds, type,
# season, episode, movie or show, its year, its imdb id, name. Unknown fields are "-". Prints nothing if it lacks the
# disc.
function lookup_disc {
    local json query
    [[ "$1" =~ ^[0-9a-fA-F]{32}$ ]] || return 0
    query="{ mediaItems(where: {releases: {some: {discs: {some: {globalDiscId: {eq: \"${1^^}\"}}}}}}) { nodes {
        title year externalids { imdb } releases { discs { globalDiscId titles {
            sourceFile duration item { title type season episode } } } } } } }"
    json="$(jq -n --arg query "$query" '{$query}' | curl -sSf -m 60 -A "$AGENT" \
        -H 'Content-Type: application/json' -d @- https://thediscdb.com/graphql)" || return 1
    jq -r --arg id "${1,,}" '
        def seconds: split(":") | reduce .[] as $n (0; . * 60 + ($n | tonumber));
        def plain: ascii_downcase | gsub("[^a-z0-9]"; "");
        [ .data.mediaItems.nodes[] as $work | $work.releases[].discs[]
          | select((.globalDiscId // "" | ascii_downcase) == $id) | .titles[]
          | select(.item != null and (.sourceFile // "" | test("^[0-9]+$")))
          | { title: (.sourceFile | tonumber), seconds: (.duration | seconds), item: .item, work: $work,
              same: ((.item.title // "" | plain) == ($work.title | plain)) } ]
        | ([.[] | select(.item.type == "MainMovie") | .item.title] | unique | length) as $movies
        # A disc with several movies is listed once under each of them.
        | group_by(.title)[] | (map(select(.same)) + .)[0]
        | ({MainMovie: "movie", Episode: "episode", Trailer: "trailer"}[.item.type // ""] // "extra") as $type
        | (if .same or $type != "movie" or $movies == 1 then .work else {title: .item.title} end) as $work
        | [.title, .seconds, $type, .item.season, .item.episode,
           $work.title, $work.year, $work.externalids.imdb, .item.title]
        | map(if . == null or . == "" then "-" else tostring end) | @tsv' <<<"$json"
}

# Search Wikidata and TVmaze, which are open data, for a name. Prints what was found, best first: kind (movie or show),
# title, year, minutes, imdb id. Uses whichever of them can be reached, and fails only if neither can.
function lookup_name {
    local found json reached shows
    [[ -n "${1// }" ]] || return 0
    if found="$(lookup_title "$1")"; then reached=1; else found=; unreachable Wikidata; fi
    if json="$(curl -sSf -m 60 -A "$AGENT" -G https://api.tvmaze.com/search/shows --data-urlencode "q=$1")"; then
        shows="$(jq -r '.[].show
                | ["show", .name, (.premiered // "")[:4], .averageRuntime // .runtime // "", .externals.imdb // ""]
                | @tsv' <<<"$json")" \
            && reached=1
    else
        unreachable TVmaze
    fi
    [[ -n "$reached" ]] || return 1
    # Wikidata seldom knows how long episodes are, and lacks some shows.
    name="$1" gawk -F'\t' -v OFS='\t' "$PLAIN"'
        $1 == "" { next }
        FILENAME == ARGV[1] {
            row[++n] = $0; title[n] = $2; key[n] = $2 $3; imdb[n] = $5; if ($5 != "") minutes[$5] = $4; next
        }
        { if ($1 == "show" && $4 == "" && $5 in minutes) $4 = minutes[$5]; seen[$5]; seen[$2 $3]; print }
        END {
            for (i = 1; i <= n; i++)
                if (!(key[i] in seen) && !(imdb[i] != "" && imdb[i] in seen) &&
                    plain(title[i], 1) == plain(ENVIRON["name"], 1)) print row[i]
        }' \
        <(echo "$shows") <(echo "$found")
}

# Print the titles of the selected disc: title, seconds, chapters, audio, subtitles.
function dvd_rows {
    local json="$WORK_FOLDER/info/titles.json"
    lsdvd -x -Oj "$WORK_FOLDER/bin/$DVD_ID" >"$json" 2>/dev/null
    jq -r 'def list: map(.langcode // "?") | join(" ") | if . == "" then "none" else . end;
           .track[] | [.ix, .length, (.chapter // [] | length), (.audio // [] | list), (.subp // [] | list)] | @tsv' \
        "$json"
}

# Pick the movie with the given name and length, in seconds, from the output of lookup_name. Prints its year, imdb id
# and title.
function movie_match {
    name="$1" gawk -F'\t' -v minutes="$((${2%.*} / 60))" "$PLAIN"'
        !done && $1 == "movie" && $3 != "" && plain($2, 1) == plain(ENVIRON["name"], 1) {
            n = split($4, a, ",")
            for (i = 1; i <= n && !done; i++) {
                d = a[i] - minutes; if (d < 0) d = -d
                if (d <= 4 || d <= a[i] * .05) { print $3 " " ($5 == "" ? "-" : $5) " " $2; done = 1 }
            }
        }'
}

# TheDiscDb can lack the year of a movie on a disc with several. Copy the lines of lookup_disc, adding the year and imdb
# id of a movie with that name and length.
function add_years {
    local title seconds type season episode work year imdb name match
    while IFS=$'\t' read -r title seconds type season episode work year imdb name; do
        if [[ "$type" == movie && "$year" == - ]]; then
            match="$(lookup_name "$work" | movie_match "$work" "$seconds")"
            [[ -n "$match" ]] && read -r year imdb match <<<"$match"
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$title" "$seconds" "$type" "$season" "$episode" "$work" "$year" "$imdb" "$name"
    done
}

# Look the selected disc up, by its id and then by its name, or only by the given name. Writes info/known.tsv (see
# lookup_disc), info/found.tsv (see lookup_name) and info/name. If that fails, nothing is changed. Either way,
# info/unreachable lists the databases that could not be reached, if any.
function lookup_dvd {
    local found have_known=1 info="$WORK_FOLDER/info" known name="${1:-$(label_name "$ID_VOL")}" rv=0
    local UNREACHABLE="$info/unreachable.new"
    rm -f "$UNREACHABLE"
    lookup_dvd_by "$1" || rv=1
    if [[ -s "$UNREACHABLE" ]]; then sort -u "$UNREACHABLE" >"$info/unreachable"; else rm -f "$info/unreachable"; fi
    rm -f "$UNREACHABLE"
    return $rv
}

function lookup_dvd_by {
    if [[ -z "$1" ]]; then
        known="$(lookup_disc "$ID_DVDMD5")" || { have_known=; unreachable TheDiscDb; }
        # The lengths must agree, or the titles are not numbered as we do.
        if [[ -n "$known" ]] && ! gawk -F'\t' 'FILENAME == ARGV[1] { len[$1 + 0] = $2; next }
                $3 ~ /^(movie|episode)$/ { n++; d = len[$1] - $2; if (d < 0) d = -d; if (d > 5 + $2 * .05) bad = 1 }
                END { exit bad || !n }' <(dvd_rows) <(echo "$known"); then
            echo 1>&2 "TheDiscDb knows this disc, but not with these titles. Not using that."
            known=
        fi
    fi
    [[ -n "$known" ]] && known="$(add_years <<<"$known")"
    if [[ -z "$known" ]]; then found="$(lookup_name "$name")" || return 1; fi
    rm -f "$info/known.tsv"
    if [[ -n "$have_known" ]]; then printf '%s' "${known:+$known$'\n'}" >"$info/known.tsv"; fi
    printf '%s' "${found:+$found$'\n'}" >"$info/found.tsv"
    echo "$name" >"$info/name"
}

# Decide if a disc holds a movie or a show, by comparing the lengths of its long titles, in seconds, with what was found
# for its name. Prints kind, minutes and reason, or nothing if neither fits, or both do.
function disc_kind {
    name="$1" gawk -F'\t' -v OFS='\x1f' -v lengths="$2" "$PLAIN"'
        function movie_fits(list,   a, n, i, j, d) {
            n = split(list, a, ",")
            for (i = 1; i <= n; i++) for (j = 1; j <= titles; j++) {
                d = len[j] / 60 - a[i]; if (d < 0) d = -d
                if (d <= 4 || d <= a[i] * .05) return 1
            }
        }
        # The length of an episode often includes advertisements.
        function show_fits(list,   a, n, i, j, fit) {
            n = split(list, a, ",")
            for (i = 1; i <= n; i++) {
                fit = 0
                for (j = 1; j <= titles; j++) if (len[j] / 60 >= a[i] * .65 && len[j] / 60 <= a[i] * 1.03 + 1) fit++
                if (fit >= 2 && fit >= titles / 2) return 1
            }
        }
        BEGIN { titles = split(lengths, len, " ") }
        $4 != "" { row[++n] = $0 }
        END {
            for (loose = 0; loose <= 1 && !movies && !shows; loose++) for (i = 1; i <= n; i++) {
                split(row[i], f, "\t")
                if (plain(f[2], loose) != plain(ENVIRON["name"], loose)) continue
                if (f[1] == "movie" && movie_fits(f[4]) && !movies++) movie = i
                if (f[1] == "show"  && show_fits(f[4])  && !shows++)  show = i
            }
            if (!movies == !shows) exit
            split(row[movies ? movie : show], f, "\t")
            what = "\"" f[2] "\"" (f[3] == "" ? "" : " (" f[3] ")")
            if (movies) print "movie", f[4], "as long as the movie " what
            else        print "show",  "",   "as long as an episode of the show " what
        }' "$WORK_FOLDER/info/found.tsv"
}

# Write info/guess.tsv: title, seconds, type, reason, chapters, audio, subtitles. Uses what lookup_dvd found, if
# anything, and otherwise only the lengths.
function guess_titles {
    local info="$WORK_FOLDER/info" kind lengths minutes more reason rows season seconds title type why
    touch "$info/guess.new"
    rows="$(dvd_rows)"
    season="$(label_season "$ID_VOL")"
    if [[ -s "$info/found.tsv" ]]; then
        lengths="$(classify_titles "$season" <<<"$rows" | gawk -F'\t' '$3 != "skip" { printf "%s ", $2 }')"
        IFS=$'\x1f' read -r kind minutes reason < <(disc_kind "$(cat "$info/name")" "$lengths")
    fi
    [[ -n "$rows" ]] && classify_titles "$season" "$kind" "$minutes" "$reason" <<<"$rows" \
        | gawk -F'\t' -v OFS='\t' '
            FILENAME == ARGV[1] {
                known = 1; type[$1] = $3; name[$1] = $9; code[$1] = $3 == "episode" ? ", season " $4 " episode " $5 : ""
                next
            }
            known && ($1 + 0) in type {
                t = type[$1 + 0]; says = "TheDiscDb knows this disc: " t " \"" name[$1 + 0] "\"" code[$1 + 0]
                # Short or minor titles stay skipped, but now have a name.
                if ($3 == "skip" && t !~ /^(movie|episode)$/) $4 = $4 ". " says
                else { $3 = t; $4 = says }
            }
            known && !(($1 + 0) in type) && $3 != "skip" {
                $3 = "extra"; $4 = "TheDiscDb knows this disc, but does not say what this title is"
            }
            { print }' <(cat "$info/known.tsv" 2>/dev/null) - \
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

# Print the titles with any choices applied: title, seconds, type, reason, chapters, audio, subtitles, name. The name is
# "-" unless the user gave one. A chapter chosen on its own, as 3.1 for chapter 1 of title 3, follows its title. Its
# line in choices.tsv has its length too.
function dvd_titles {
    touch "$WORK_FOLDER/info/choices.tsv"
    gawk -F'\t' -v OFS='\t' '
        FILENAME == ARGV[1] {
            type[$1] = $2; name[$1] = $3
            if ($1 ~ /\./) length_of[$1] = $4
            next
        }
        $1 in type { $3 = type[$1]; $4 = "chosen by you" }
        {
            print $0, ($1 in name && name[$1] != "" ? name[$1] : "-")
            for (c = 1; c < 100; c++) {
                t = $1 "." c
                if (t in length_of)
                    print t, length_of[t], type[t], "chosen by you", 1, $6, $7, (name[t] != "" ? name[t] : "-")
            }
        }' \
        "$WORK_FOLDER/info/choices.tsv" "$WORK_FOLDER/info/guess.tsv"
}

# Print the length in seconds of chapter C of title T, from lsdvd: chapter_seconds T C
function chapter_seconds {
    jq -r --argjson t "$((10#$1))" --argjson c "$((10#$2))" \
        '.track[] | select(.ix == $t) | .chapter[] | select(.ix == $c) | .length' \
        "$WORK_FOLDER/info/titles.json" 2>/dev/null
}

# Write info/titles.tsv, the titles to transcode, from the guesses and choices. Trailers are not transcoded.
function write_titles {
    dvd_titles | gawk -F'\t' -v OFS='\t' '$3 !~ /^(skip|trailer)$/ { print $1, $2 }' >"$WORK_FOLDER/info/titles.tsv"
}

# lookup_title NAME   Search Wikidata for movies and shows. Prints lines of
# kind<TAB>title<TAB>year<TAB>minutes[,minutes...]<TAB>imdb id, best match first. A full text search: the faster prefix
# search does not find "Mr. Deeds" for
# "mr deeds", and labels have no punctuation.
function lookup_title {
    local name="${1//[^[:alnum:] ]/ }" json
    json="$(curl -sSf -m 60 -A "$AGENT" -H 'Accept: application/sparql-results+json' \
        https://query.wikidata.org/sparql --data-urlencode query@- <<SPARQL
SELECT ?item ?itemLabel ?kind (MIN(YEAR(?date)) AS ?year) (GROUP_CONCAT(DISTINCT ?length; separator=",") AS ?minutes)
       (SAMPLE(?imdb) AS ?imdbid) (MIN(?order) AS ?rank) WHERE {
  SERVICE wikibase:mwapi {
    bd:serviceParam wikibase:endpoint "www.wikidata.org"; wikibase:api "Search";
                    mwapi:srsearch "$name"; mwapi:language "en"; mwapi:limit "30".
    ?item wikibase:apiOutputItem mwapi:title. ?order wikibase:apiOrdinal true.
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

# Read the text in the menus of the selected disc, into info/menu.tsv: the title that the buttons of a menu page play,
# or "-" if none or several, and its text with "|" between lines. Menu text is a picture, so expect mistakes in it.
function read_menu {
    local info="$WORK_FOLDER/info" tool
    [[ -f "$info/menu.tsv" ]] && return
    for tool in dvdunauthor tesseract; do
        command -v $tool >/dev/null && continue
        echo 1>&2 "Can not read the disc menu without $tool: sudo apt install dvdauthor tesseract-ocr"
        return 1
    done
    echo 1>&2 "Reading the disc menu"
    (
        tmp="$(mktemp -d "$WORK_FOLDER/menu.XXXXXX")" || exit 1
        trap 'rm -rf "$tmp"' EXIT
        mkdir -p "$tmp/disc/VIDEO_TS" "$tmp/out" && cd "$tmp/out" || exit 1
        # dvdunauthor unpacks the whole disc, so give it only the start of each title.
        for file in "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS"/*; do
            case "$file" in
                */VTS_*_[1-9].VOB) head -c 1M "$file" >"$tmp/disc/VIDEO_TS/${file##*/}" ;;
                *)                 ln -s "$file" "$tmp/disc/VIDEO_TS/" ;;
            esac
        done
        timeout 600 nice dvdunauthor ../disc </dev/null >"$LOGDIR/menu.log" 2>&1
        [[ -s dvdauthor.xml ]] || exit 1
        # Print each page that has buttons, and the title they play. A menu numbers the titles within its own title set,
        # except the menu of the whole disc.
        gawk -v OFS='\t' '
            FILENAME == ARGV[1] { global[$2, $3] = $1; next }
            /<vmgm>/             { set = 0 }
            /<titleset>/         { set = ++sets }
            /<titles>/           { exit_titles = 1 }
            /<\/titles>/         { exit_titles = 0 }
            exit_titles          { next }
            /<vob file="/        { split($0, q, "\""); page = q[2] }
            /<button /           { button = 1; if (!(page in plays)) { plays[page] = ""; order[++n] = page } }
            button && match($0, /jump (titleset ([0-9]+) )?title ([0-9]+)/, m) {
                s = m[2] != "" ? m[2] : set; t = s ? global[s, m[3]] : m[3]
                if (t != "" && !((page, t) in seen)) { seen[page, t]; count[page]++; plays[page] = t }
            }
            /<\/button>/         { button = 0 }
            END { for (i = 1; i <= n; i++) print order[i], (count[order[i]] == 1 ? plays[order[i]] : "-") }' \
            <(jq -r '.track[] | "\(.ix) \(.vts) \(.ttn)"' "$info/titles.json") dvdauthor.xml | head -80 \
            | while IFS=$'\t' read -r page title; do
                nice ffmpeg -hide_banner -nostdin -v error -y -i "$page" -frames:v 1 \
                    -vf 'scale=2160:1440:flags=lanczos,format=gray' page.png 2>>"$LOGDIR/menu.log" \
                    || continue
                text="$(timeout 60 nice tesseract page.png - --psm 11 2>/dev/null \
                    | tr '\t' ' ' | grep '[[:alnum:]]' | paste -sd'|')"
                [[ -n "$text" ]] && printf '%s\t%s\n' "$title" "$text"
            done | gawk '!seen[$0]++' >"$info/menu.new"
        mv "$info/menu.new" "$info/menu.tsv"
    )
}

# Find which episodes a disc holds by looking for their names in its menu. Takes the file of episode_names, the season
# if known, and the episode titles in order. Prints season, first episode, and how many names were found, if that is
# clear.
function menu_episodes {
    gawk -F'\t' -v season="$2" -v titles="$3" '
        function words(s) { s = tolower(s); gsub(/\x27/, "", s); gsub(/[^[:alnum:]]+/, " ", s); return " " s " " }
        # Is most of a name in the text? Some words may have been misread.
        function named(name, text,   a, n, i, all, got) {
            n = split(words(name), a, " ")
            for (i = 1; i <= n; i++) { all += length(a[i]); if (index(text, " " a[i] " ")) got += length(a[i]) }
            return all && got >= all * .75
        }
        FILENAME == ARGV[1] { text[$1] = text[$1] words($2); next }
        $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && (season == "" || $1 + 0 == season + 0) { name[$1 + 0, $2 + 0] = $3 }
        END {
            n = split(titles, title, " ")
            # A title without a page of its own can be named on any other page.
            for (key in name) {
                split(key, k, SUBSEP); found = own = 0
                for (i = 1; i <= n; i++) if ((k[1], k[2] + i - 1) in name) {
                    t = title[i] + 0
                    if (named(name[k[1], k[2] + i - 1], t in text ? text[t] : text["-"])) { found++; own += t in text }
                }
                if (found > best) { second = best; best = found; best_own = own; at = key }
                else if (found > second) second = found
            }
            if (!best || best == second || best < n * .6 || (best < 2 && !(n == 1 && best_own))) exit
            split(at, k, SUBSEP); print k[1], k[2], best
        }' "$WORK_FOLDER/info/menu.tsv" "$1"
}

# Find the names of the movies on a disc with several, by searching for the text in its menu. Writes
# info/menu-movies.tsv: title, name and year. Only suggestions.
function menu_movies {
    local info="$WORK_FOLDER/info" page line found title seconds match
    while IFS=$'\t' read -r page line; do
        found="$(lookup_name "$line")" || return 1
        while IFS=$'\t' read -r title seconds; do
            [[ "$page" == - || "$page" == "$title" ]] || continue
            match="$(movie_match "$line" "$seconds" <<<"$found")"
            [[ -n "$match" ]] && printf '%s\t%s (%s)\n' "$title" "${match#* * }" "${match%% *}"
        done < <(dvd_titles | gawk -F'\t' -v OFS='\t' '$3 == "movie" { print $1, $2 }')
    done < <(gawk -F'\t' -v OFS='\t' '
        # Each line, and each two lines that may be one name, but not the usual buttons.
        function add(s) {
            gsub(/[^[:alnum:]\x27&:,. -]/, " ", s); gsub(/ +/, " ", s); gsub(/^ | $/, "", s)
            if (s ~ /[[:alpha:]][[:alpha:]][[:alpha:]]/ && s !~ usual && !(($1, tolower(s)) in seen) && n < 24) {
                seen[$1, tolower(s)]; n++; print $1, s
            }
        }
        BEGIN {
            IGNORECASE = 1
            usual = "^(play|start|scenes?|chapters?|main|menu|previous|next|back|languages?|audio|subtitles?|" \
                "special|bonus|features?|trailers?|set ?up|options|select(ion|ions)?|movies?|the|film|" \
                "english|spanish|french|espa.ol|fran.ais|on|off| )+$"
        }
        {
            m = split($2, line, "|")
            for (i = 1; i <= m; i++) { add(line[i]); if (i < m) add(line[i] " " line[i + 1]) }
        }' "$info/menu.tsv") \
        | sort -u >"$info/menu-movies.new"
    mv "$info/menu-movies.new" "$info/menu-movies.tsv"
}

# Guess what a disc is from its volume label, title lengths and Wikidata, and write info/media.conf. A match is used
# only if it has the same name and, for movies, about the same length, and no other match comes close. Otherwise the
# candidates are listed in media.conf for a human to choose from.
function create_media_conf {
    local conf="$1" discdb episode first found imdb info="$WORK_FOLDER/info" kind=movie known_name known_season
    local known_title lengths loose main match menu name names offline part season seconds title titles type why year
    if [[ ! -f "$info/found.tsv" ]]; then
        if lookup_dvd; then
            guess_titles || return 1
        else
            # Best effort: the name in the label, marked as not sure.
            echo "Title lookup failed, using the name in the volume label." \
                 "To try again: $TROGNAME.sh --choose $DVD_LABEL search"
            offline=1
        fi
    fi
    name="$(cat "$info/name" 2>/dev/null)"
    [[ -n "$offline" || -z "$name" ]] && name="$(label_name "$ID_VOL")"
    season="$(label_season "$ID_VOL")"
    [[ "${ID_VOL,,}" =~ [_\ 0-9]d(is[ck])?[_\ ]?0*1$ ]] && first=1
    if [[ -s "$info/known.tsv" ]]; then
        # The first episode, or else the longest movie.
        IFS=$'\t' read -r known_title seconds type season episode title year imdb known_name < <(
            sort -t$'\t' -k3,3 -k2,2nr "$info/known.tsv" \
                | gawk -F'\t' '$3 == "episode" { if (!e || $1 < e) { e = $1; line = $0 } }
                $3 == "movie" && !e && !m++ { line = $0 } END { print line }')
        kind=movie discdb=1 why="TheDiscDb knows this disc by its DVDMD5"
        if [[ "$type" == episode ]]; then kind=show; else main="$known_title"; fi
        # A movie on several discs, e.g. "... Special Extended Edition Part 2".
        [[ "$type" == movie && "$known_name" =~ [Pp]art\ *([0-9]+)$ ]] && part="${BASH_REMATCH[1]}"
        first="$(grep -oE '[0-9]+' <<<"$episode" | head -1)"
        [[ "$season" =~ ^[0-9]+$ ]] || season=
        [[ "$year" == - ]] && year=
        [[ "$imdb" == - ]] && imdb=
    else
        dvd_titles | cut -f3 | grep -qx episode && kind=show
        lengths="$(dvd_titles \
            | gawk -F'\t' -v kind=$kind '$3 == (kind == "show" ? "episode" : "movie") { printf "%s ", $2 }')"
        found="$(cat "$info/found.tsv" 2>/dev/null)"
        # Try the exact name first, then without The, A or An: labels often lack it.
        for loose in 0 1; do
            [[ -n "$match" ]] && break
            match="$(name="$name" gawk -F'\t' -v loose=$loose -v kind="$kind" -v lengths="$lengths" "$PLAIN"'
                # How far a movie is from the titles: the smallest difference, in minutes.
                function off_by(list,   i, j, n, a, d, best) {
                    best = 999; n = split(list, a, ",")
                    for (i = 1; i <= n; i++) for (j = 1; j <= titles; j++) {
                        d = a[i] - int((len[j] + 30) / 60); if (d < 0) d = -d; if (d < best) { best = d; near = a[i] }
                    }
                    return best
                }
                # Prefer a show whose episodes can be this long. Many lengths are unknown.
                function off_show(list,   i, j, n, a) {
                    n = split(list, a, ","); if (!n) return 0
                    for (i = 1; i <= n; i++) for (j = 1; j <= titles; j++)
                        if (len[j] / 60 >= a[i] * .65 && len[j] / 60 <= a[i] * 1.03 + 1) return 0
                    return 3
                }
                BEGIN { titles = split(lengths, len, " ") }
                $1 == kind && plain($2, loose) == plain(ENVIRON["name"], loose) {
                    d = kind == "show" ? off_show($4) : off_by($4)
                    if (kind == "movie" && d > 4 && d > near * .05) next
                    if (!n++ || d < best) { second = n > 1 ? best : 999; best = d; line = $0 }
                    else if (d < second) second = d
                }
                END { if (n && second - best >= 3) print line }' <<<"$found")"
        done
        # Not read with IFS=tab, which would merge empty fields.
        title="$(cut -f2 <<<"$match")" year="$(cut -f3 <<<"$match")" imdb="$(cut -f5 <<<"$match")"
        # With several long titles, the movie is the one closest to its known length.
        [[ "$kind" == movie ]] && main="$(dvd_titles | gawk -F'\t' -v list="$(cut -f4 <<<"$match")" '
            BEGIN { n = split(list, a, ",") }
            $3 == "movie" { for (i = 1; i <= n; i++) {
                d = $2 / 60 - a[i]; if (d < 0) d = -d
                if (main == "" || d < best) { best = d; main = $1 }
            } }
            END { print main }')"
        why="the only close match for \"$name\""
        [[ -z "$match" ]] && title="$(sed -E 's/\b(.)/\u\1/g' <<<"$name")"
        [[ -z "$match" ]] && why="guessed from the name \"$name\", without a clear match"
        [[ -n "$offline" ]] && why="no database could be reached, so guessed from the name \"$name\""
        # What the databases do not know may be in the menu of the disc.
        if [[ "$kind" == show && -n "$imdb" && ( -z "$season" || -z "$first" ) ]]; then
            titles="$(dvd_titles | gawk -F'\t' '$3 == "episode" { printf "%s ", $1 }')"
            names="$(episode_names "$imdb")" && read_menu && menu="$(menu_episodes "$names" "$season" "$titles")"
            [[ -n "$menu" ]] && read -r season first menu <<<"$menu" \
                && why+=". Its menu names $menu of the $(wc -w <<<"$titles") episodes"
        elif [[ "$kind" == movie && -z "$offline" ]] && (( $(dvd_titles | cut -f3 | grep -cx movie) > 1 )); then
            read_menu && menu_movies
        fi
    fi
    {
        echo "# What this disc is. Edit it, then run: rip.sh --jellyfin $DVD_LABEL"
        [[ -z "$match$discdb" ]] && echo "# NOT SURE: no single match was found, please check."
        echo "KIND=$kind            # movie or show"
        echo "TITLE=${title@Q}"
        echo "YEAR=${year@Q}"
        echo "IMDB=${imdb@Q}"
        echo "WHY=${why@Q}"
        echo "# Movies only. The title that is this movie. If empty, the longest."
        echo "MAIN=$main"
        echo "# Movies only. The part of a movie on several discs that this disc holds."
        echo "# If empty, the whole movie."
        echo "PART=$part"
        echo "# Shows only. Episodes are numbered in title order."
        echo "SEASON=$season"
        echo "FIRST_EPISODE=$first"
        echo "# 1: use the movies and episodes in known.tsv, from TheDiscDb, instead."
        echo "DISCDB=$discdb"
        [[ -n "$found" ]] \
            && printf '\n# Found in Wikidata and TVmaze: kind, title, year, minutes, imdb id\n' \
            && sed 's/^/#   /' <<<"$found"
    } >"$conf"
    return 0
}

# Change a setting in media.conf: set_media KEY VALUE
function set_media {
    local conf="$WORK_FOLDER/info/media.conf"
    key="$1" line="$1=${2@Q}" gawk 'index($0, ENVIRON["key"] "=") == 1 { print ENVIRON["line"]; done = 1; next }
        { print } END { if (!done) print ENVIRON["line"] }' "$conf" >"$conf.new" && mv "$conf.new" "$conf"
}

# Change what was decided about a disc. The commands are in its report.md.
function choose_dvd {
    local label="$1" what="$2" value="$3" type="$4" name="$5" chapter info conf line rez seconds file
    load_dvd "$label" || return 1
    info="$WORK_FOLDER/info" conf="$WORK_FOLDER/info/media.conf"
    if [[ "$what" != @(search|name) && ! -f "$conf" ]]; then create_media_conf "$conf" || return 1; fi
    case "$what" in
        name)
            [[ "$value" == @(movie|show) && -n "${type// }" ]] \
                || { echo "Usage: $TROGNAME.sh --choose LABEL name movie|show \"NAME (YEAR)\""; return 1; }
            # No lookup: this must work when no database can be reached.
            [[ -f "$conf" ]] \
                || echo "# What this disc is. Edit it, then run: rip.sh --jellyfin $label" >"$conf" \
                || return 1
            name="$type" type=
            [[ "$name" =~ ^(.*[^ ])\ *\(([0-9]{4})\)$ ]] && name="${BASH_REMATCH[1]}" type="${BASH_REMATCH[2]}"
            set_media KIND  "$value"
            set_media TITLE "$name"
            set_media YEAR  "$type"
            set_media IMDB  ""
            set_media WHY   "chosen by you"
            set_media DISCDB ""
            set_media MAIN ""
            sed -i '/^# NOT SURE/d' "$conf" ;;
        title)
            # A chapter of a title, as 3.1, is a title of its own.
            if [[ "$value" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
                chapter="$(chapter_seconds "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}")" seconds="$chapter"
            else
                seconds="$(gawk -F'\t' -v t="$value" '$1 "" == t { print $2 }' "$info/guess.tsv")"
            fi
            [[ -n "$seconds" ]] || { echo "There is no title $value"; return 1; }
            [[ "$type" == @(movie|episode|extra|audio-only|trailer|skip) ]] \
                || { echo "Not a type: $type. Use movie, episode, extra, audio-only, trailer or skip."; return 1; }
            # An episode can be given its number, and then its name: title 3.1 episode S01E14 "NAME".
            [[ "$type" == episode && "$name" =~ ^S[0-9]+E[0-9]+(-E[0-9]+)?$ ]] && name+="${6:+ $6}"
            name="$(tr -d '\\/:*?"<>|\t\n' <<<"$name")"
            {
                gawk -F'\t' -v t="$value" '$1 "" != t' "$info/choices.tsv"
                printf '%s\t%s\t%s%s\n' "$value" "$type" "$name" "${chapter:+$'\t'$chapter}"
            } >"$info/choices.new" && mv "$info/choices.new" "$info/choices.tsv" || return 1
            write_titles
            [[ "$type" == movie   ]] && set_media KIND movie
            [[ "$type" == episode ]] && set_media KIND show
            if [[ "$type" == @(skip|trailer) ]]; then
                for rez in $DVD_REZ; do
                    [[ -d "$DVDS/queue" ]] && queue_edit remove "$rez" "$label"$'\t'"$value"$'\t'"$seconds"
                    file="$(transcoded_file "$rez" "$label" "$value")"
                    [[ -f "$file" ]] && echo "No longer needed, delete it if you like: $file"
                done
            else
                transcode_missing "$label"
            fi ;;
        match)
            [[ "$value" =~ ^[0-9]+$ ]] && line="$(sed -n 's/^#   //p' "$conf" | sed -n "$((10#$value))p")"
            [[ -n "$line" ]] || { echo "There is no match $value"; return 1; }
            set_media KIND  "$(cut -f1 <<<"$line")"
            set_media TITLE "$(cut -f2 <<<"$line")"
            set_media YEAR  "$(cut -f3 <<<"$line")"
            set_media IMDB  "$(cut -f5 <<<"$line")"
            set_media WHY   "chosen by you"
            set_media DISCDB ""
            set_media MAIN ""
            sed -i '/^# NOT SURE/d' "$conf" ;;
        search)
            lookup_dvd "$value" || { echo "Title lookup failed, nothing was changed"; return 1; }
            guess_titles && create_media_conf "$conf" || return 1
            transcode_missing "$label" ;;
        season|first-episode)
            [[ "$value" =~ ^[0-9]+$ ]] || { echo "Not a number: $value"; return 1; }
            if [[ "$what" == season ]]; then set_media SEASON "$value"; else set_media FIRST_EPISODE "$value"; fi
            set_media DISCDB "" ;;
        part)
            # The part of a movie on several discs. 0: the whole movie.
            [[ "$value" =~ ^[0-9]+$ ]] || { echo "Not a number: $value"; return 1; }
            if (( 10#$value )); then set_media PART "$((10#$value))"; else set_media PART ""; fi ;;
        *)  echo "Usage: $TROGNAME.sh --choose LABEL title N[.CHAPTER] TYPE [SnnEnn] [NAME] |" \
                 "match N | search [NAME] | name movie|show \"NAME (YEAR)\" | season N | first-episode N | part N"
            return 1 ;;
    esac
    jellyfin_dvds "$label"
    echo "Done. See $info/report.md"
}

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
