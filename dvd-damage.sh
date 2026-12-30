#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# dvd-damage.sh: the blocks that could not be read when a DVD was copied, and
# the titles they damage.
# Sourced by dvd-utils.sh. It only defines settings and functions: sourcing it
# starts nothing.
#
# dvdbackup skips a block it can not read, and leaves zeros in its place. Its log
# names each area it skipped. They are kept in
#
#     info/skipped.tsv   FILE<TAB>FIRST<TAB>LAST<TAB>WHO, one line per area
#
# FILE is VIDEO_TS (the main menus), VTS_nn_0 (the menus of title set nn) or
# VTS_nn_1 (the titles of set nn). Blocks count from the start of that .VOB; the
# parts VTS_nn_1.VOB, VTS_nn_2.VOB... count as one file. WHO is the titles that
# play the area, "menu", or "-" if nothing plays it: copy protection puts blocks
# that can not be read where no player goes.
# A title plays an area if libdvdnav, which follows the commands of the disc as a
# player does, plays a cell that holds it. A cell that is only listed in a program
# chain does not count. If libdvdnav can not play the title, every listed cell
# counts.
#
#     info/damage.tsv    TITLE<TAB>BLOCKS<TAB>OF<TAB>PERCENT<TAB>AT<TAB>SECONDS
#
# One line per damaged title: the blocks lost, of how many blocks it plays, where
# the first damage is (seconds into the title), and about how many seconds are
# lost. The file is there only while a title is damaged, so it marks damaged discs.

DVD_DAMAGE_MAIN=2    # percent: a movie or episode more damaged is not transcoded
DVD_DAMAGE_OTHER=3   # percent: the same for any other title

# gawk functions to read an IFO file, given as the numbers that od -tu1 prints.
IFO_AWK='
    { for (i = 1; i <= NF; i++) b[nb++] = $i }
    function u16(o) { return b[o] * 256 + b[o + 1] }
    function u32(o) { return u16(o) * 65536 + u16(o + 2) }
    function bcd(x) { return int(x / 16) * 10 + x % 16 }
    # The playback time at o, in seconds. The top bits of the frames say the rate.
    function play_time(o) {
        return bcd(b[o]) * 3600 + bcd(b[o + 1]) * 60 + bcd(b[o + 2]) \
            + bcd(b[o + 3] % 64) / (int(b[o + 3] / 64) == 1 ? 25 : 29.97)
    }'

# Print the areas that dvdbackup skipped, from its log: FILE FIRST LAST.
# dvdbackup_skipped LOG VIDEO_TS [running]   VIDEO_TS is the copy, for the sizes of
# the parts. With "running", the copy goes on: an area it is still reading is left out.
function dvdbackup_skipped {
    tr '\r' '\n' <"$1" | gawk -v dir="$2" -v running="$3" '
        function blocks(file,   cmd, size) {
            cmd = "stat -c %s \"" dir "/" file "\" 2>/dev/null"; size = 0
            cmd | getline size; close(cmd)
            return int(size / 2048)
        }
        # Blocks of a title count from the start of VTS_nn_1.VOB. A number smaller
        # than the parts before it counts from the start of its own part.
        function place(file, block,   i, before) {
            if (file !~ /^VTS_[0-9][0-9]_[1-9]\.VOB$/) return block
            for (i = 1; i < substr(file, 8, 1); i++) before += blocks(substr(file, 1, 7) i ".VOB")
            return block < before ? block + before : block
        }
        function area(file) {
            return file ~ /_[1-9]\.VOB$/ ? substr(file, 1, 7) "1" : substr(file, 1, length(file) - 4)
        }
        function end_of(file,   i, size, all) {
            if (file !~ /_[1-9]\.VOB$/) return blocks(file) - 1
            for (i = 1; (size = blocks(substr(file, 1, 7) i ".VOB")) > 0; i++) all += size
            return all - 1
        }
        !open && match($0, /Error reading ([A-Z0-9_]+\.VOB) at block ([0-9]+)/, m) {
            file = m[1]; first = place(file, m[2] + 0); open = 1
        }
        open && match($0, /first readable block is ([0-9]+)/, m) {
            print area(file), first, place(file, m[1] + 0) - 1; open = 0
        }
        # The fixed dvdbackup (see CLAUDE.md) gives all it skipped, from the first block.
        open && match($0, /moving on, padding ([0-9]+) blocks/, m) {
            print area(file), first, first + m[1] - 1; open = 0
        }
        # Nothing could be read up to the end of the file.
        END { if (open && running == "") print area(file), first, end_of(file) }'
}

# Print the cells of every title, as the tables of the disc list them:
# TITLE VTS PGC CELL FIRST LAST SECONDS.   dvd_title_cells VIDEO_TS
function dvd_title_cells {
    local dir="$1" titles vts
    # Each title, its title set, and its number in that set (TT_SRPT).
    titles="$(od -An -v -tu1 "$dir/VIDEO_TS.IFO" | gawk "$IFO_AWK"'
        END {
            o = u32(0xC4) * 2048
            for (t = 1; t <= u16(o); t++) print t, b[o + 2 + t * 12], b[o + 3 + t * 12]
        }')" || return 1
    for vts in $(gawk '{ print $2 }' <<<"$titles" | sort -nu); do
        od -An -v -tu1 "$(printf '%s/VTS_%02d_0.IFO' "$dir" "$vts")" \
            | gawk -v titles="$titles" -v vts="$vts" "$IFO_AWK"'
            END {
                split(titles, line, "\n")
                for (i in line) { split(line[i], f, " "); if (f[2] == vts) title[f[3]] = f[1] }
                ptt = u32(0xC8) * 2048; pgci = u32(0xCC) * 2048; count = u16(ptt)
                for (ttn = 1; ttn <= count; ttn++) {
                    if (!(ttn in title)) continue
                    # The chapters of the title, each a program chain and program.
                    o = ptt + u32(ptt + 4 + ttn * 4)
                    end = ttn < count ? ptt + u32(ptt + 8 + ttn * 4) : ptt + u32(ptt + 4) + 1
                    delete seen
                    for (; o < end; o += 4) {
                        pgc = u16(o)
                        if (pgc in seen) continue
                        seen[pgc]
                        po = pgci + u32(pgci + 4 + pgc * 8); table = po + u16(po + 0xE8)
                        for (c = 0; c < b[po + 3]; c++)
                            printf "%d %d %d %d %d %d %.3f\n", title[ttn], vts, pgc, c + 1,
                                u32(table + c * 24 + 8), u32(table + c * 24 + 20), play_time(table + c * 24 + 4)
                    }
                }
            }'
    done
}

# Print the cells that libdvdnav plays for a title of the copy, in order: PGC CELL.
# The last line is "end", or "stopped" if it stopped with an error: ffmpeg does
# that on some discs that players play well. Fails if it plays no cell at all.
# played_cells TITLE
function played_cells {
    local cells
    cells="$(nice -n 10 ffmpeg -nostdin -v trace -f dvdvideo -title "$1" -i "$WORK_FOLDER/bin/$DVD_ID" \
            -map 0:v:0 -c copy -f null - 2>&1 \
        | gawk '/new cell:/ { want = 1; next }
            want && match($0, /cur_celln=([0-9]+) cur_pgcn=([0-9]+)/, m) { print m[2], m[1]; want = 0; n++ }
            /dvdnav error|Error during demuxing/ { error = 1 }
            END { if (n) print error ? "stopped" : "end" }'
        exit "${PIPESTATUS[0]}")" && [[ -n "$cells" ]] && echo "$cells"
}

# Print the cells a title plays: PGC CELL. Those libdvdnav played, and if it
# stopped early, every listed cell after the last one it reached.
# title_cells TITLE CELLS   CELLS is what dvd_title_cells printed.
function title_cells {
    local played
    if ! played="$(played_cells "$1")"; then
        echo 1>&2 "libdvdnav can not play title $1, so every cell it lists counts"
        gawk -v t="$1" '$1 == t { print $3, $4 }' <<<"$2"
        return
    fi
    [[ "${played##*$'\n'}" == stopped ]] && echo 1>&2 "libdvdnav stopped in title $1, so every cell after that counts"
    gawk -v t="$1" '
        FILENAME == ARGV[1] {
            if ($1 == "stopped") stopped = 1; else if ($1 != "end") { print; last = $1 " " $2 }
            next
        }
        stopped && $1 == t { listed[++n] = $3 " " $4; if (listed[n] == last) from = n + 1 }
        END { if (stopped) for (i = from ? from : 1; i <= n; i++) print listed[i] }' <(echo "$played") <(echo "$2")
}

# Find the titles that the skipped areas damage. Reads the areas (FILE FIRST LAST)
# on stdin, and writes info/skipped.tsv and info/damage.tsv, or deletes them if
# there is nothing to put in them.
function find_damage {
    local areas cells info="$WORK_FOLDER/info" played title
    areas="$(gawk 'NF >= 3 { print $1, $2, $3 }')"
    if [[ -z "$areas" ]]; then
        rm -f "$info/skipped.tsv" "$info/damage.tsv"
        return
    fi
    cells="$(dvd_title_cells "$WORK_FOLDER/bin/$DVD_ID/VIDEO_TS")" || { echo "Can not read the IFO files"; return 1; }
    # Only a title whose cells hold a skipped block needs to be played.
    for title in $(gawk 'FILENAME == ARGV[1] { if ($1 ~ /_1$/) { file[++n] = $1; first[n] = $2; last[n] = $3 }; next }
            {
                for (i = 1; i <= n; i++)
                    if (file[i] == sprintf("VTS_%02d_1", $2) && first[i] <= $6 && last[i] >= $5) { print $1; break }
            }' \
            <(echo "$areas") <(echo "$cells") | sort -nu); do
        echo "Checking which cells title $title plays"
        played+="$(title_cells "$title" "$cells" | gawk -v t="$title" '{ print t, $0 }')"$'\n'
    done
    gawk -v OFS='\t' -v skipped="$info/skipped.new" -v damage="$info/damage.new" '
        FILENAME == ARGV[1] { file[++n] = $1; first[n] = $2; last[n] = $3; next }
        FILENAME == ARGV[2] { cell[$1, $3, $4] = $2 " " $5 " " $6 " " $7; next }
        # A cell played by title $1, in order.
        ($1, $2, $3) in cell {
            t = $1; split(cell[$1, $2, $3], c, " ")
            if ((t, c[2], c[3]) in seen) next   # played again: counts once
            seen[t, c[2], c[3]]
            size = c[3] - c[2] + 1
            for (i = 1; i <= n; i++) {
                if (file[i] != sprintf("VTS_%02d_1", c[1]) || first[i] > c[3] || last[i] < c[2]) continue
                a = first[i] > c[2] ? first[i] : c[2]; z = last[i] < c[3] ? last[i] : c[3]
                if (!(t in lost)) at[t] = time[t] + (a - c[2]) / size * c[4]
                lost[t] += z - a + 1
                if (!((i, t) in plays)) { plays[i, t]; who[i] = who[i] (who[i] == "" ? "" : ",") t }
            }
            blocks[t] += size; time[t] += c[4]
        }
        END {
            for (i = 1; i <= n; i++)
                print file[i], first[i], last[i], who[i] != "" ? who[i] : file[i] ~ /_1$/ ? "-" : "menu" >skipped
            for (t in lost)
                printf "%d\t%d\t%d\t%.2f\t%d\t%d\n", t, lost[t], blocks[t],
                    ((p = 100 * lost[t] / blocks[t]) < 0.01 ? 0.01 : p), at[t],
                    lost[t] / blocks[t] * time[t] + 0.5 >damage
        }' <(echo "$areas") <(echo "$cells") <(printf '%s' "$played") || return 1
    mv "$info/skipped.new" "$info/skipped.tsv"
    if [[ -s "$info/damage.new" ]]; then
        sort -n "$info/damage.new" >"$info/damage.tsv"
    else
        rm -f "$info/damage.tsv"
    fi
    rm -f "$info/damage.new"
}

# Has a disc damaged titles? dvd_damaged LABEL
function dvd_damaged {
    [[ -s "$DVDS/by-label/$1/info/damage.tsv" ]]
}

# Print the damage of a title: PERCENT AT SECONDS. Fails if it has none.
function title_damage {
    gawk -F'\t' -v t="$1" '$1 == t { print $4, $5, $6; found = 1 } END { exit !found }' \
        "$WORK_FOLDER/info/damage.tsv" 2>/dev/null
}

# Print the damage limit, in percent, for a title of type $1.
function damage_limit {
    [[ "$1" == movie || "$1" == episode ]] && echo "$DVD_DAMAGE_MAIN" || echo "$DVD_DAMAGE_OTHER"
}

# Is title $1, of type $2, more damaged than its limit?
function too_damaged {
    local percent
    read -r percent _ < <(title_damage "$1") || return 1
    gawk -v p="$percent" -v limit="$(damage_limit "$2")" 'BEGIN { exit !(p > limit) }'
}

# Copy blocks FIRST to LAST of the titles of a title set from one VIDEO_TS folder
# to another, in place.   copy_blocks FROM TO VTS_nn_1 FIRST LAST
function copy_blocks {
    local a first="$4" from="$1" last="$5" part set="$3" size start=0 to="$2" z
    for part in "$to/${set%1}"[1-9].VOB; do
        size=$(( $(stat -c %s "$part") / 2048 ))
        a=$(( first > start ? first : start )) z=$(( last < start + size - 1 ? last : start + size - 1 ))
        if (( a <= z )); then
            "$DD" if="$from/${part##*/}" of="$part" bs=2048 skip=$((a - start)) seek=$((a - start)) \
                count=$((z - a + 1)) conv=notrunc status=none || return 1
        fi
        (( start += size ))
    done
}

# Compare the damaged areas of a title set with what dvdbackup skipped when it
# read the set again. Prints "copy FILE FIRST LAST" for what it read now, and
# "keep FILE FIRST LAST" for what it still could not read. Areas of other title
# sets, menus, and areas that nothing plays are kept as they are.
# repaired_areas VTS_nn_1 NEW_SKIPPED <SKIPPED.TSV
function repaired_areas {
    gawk -v set="$1" 'FILENAME == ARGV[1] { if ($1 == set) { first[++n] = $2; last[n] = $3 }; next }
        $1 != set || $4 == "-" { print "keep", $1, $2, $3; next }
        {
            from = $2
            for (i = 1; i <= n; i++) {
                if (last[i] < from || first[i] > $3) continue
                if (first[i] > from) print "copy", $1, from, first[i] - 1
                a = first[i] > from ? first[i] : from; z = last[i] < $3 ? last[i] : $3
                print "keep", $1, a, z
                from = z + 1
            }
            if (from <= $3) print "copy", $1, from, $3
        }' <(printf '%s\n' "$2") -
}
