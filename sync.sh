#!/bin/bash
# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
#
# sync.sh: upload the DVDs copied on this ripping box to the home server.
#
#   sync.sh [--upload] [LABEL...]                    upload (the default)
#   sync.sh --remove-local-after-upload [LABEL...]   upload, then remove from
#                                                    this ripping box
#   sync.sh --remote-report-on-issues >fix.sh        a script to fix the server
#
# LABEL is a disc's folder name in by-label, such as DVDID:2b2bcab9e7e9485d.
# Without one, every disc on this ripping box whose copy is done is uploaded.
#
# A ripping box is a computer that copies and transcodes discs. There can be
# several. Each uploads the discs it holds, one disc at a time, never all of
# ~/DVDs at once: a disc that was uploaded and then removed from the ripping box
# stays on the server, and so do the discs of other ripping boxes.
# The ripping box that holds a disc owns it: its copy replaces the server's copy.
#
#   by-label/DVDID:<id>/   mirrored with rsync --delete. Unchanged files are not
#                          sent again; changed files are.
#   its links              the by-<idtype>/ and jellyfin*/ links into that folder.
#                          A link on the server into that folder that the ripping
#                          box does not have, with the same target, is removed. A
#                          link path another disc has on the server is left to
#                          it, and reported.
#
# Only a disc whose copy is done (bin/.done) is uploaded. queue/, work-*/ and the
# files Jellyfin writes beside the links are not: they belong to the ripping box.
#
# --remove-local-after-upload also removes from this ripping box each disc the
# server now has the same, once nothing of it waits to be transcoded, it is not
# being copied or transcoded, and none of its titles is damaged (a damaged disc
# can be inserted again, and needs bin/ for that). Files Jellyfin wrote beside
# its links (.nfo, trickplay) are left.
#
# --remote-report-on-issues writes a bash script: for each issue on the server,
# comments that describe it, then the commands that fix it, if there are any.
# Read it, delete what is not to be done, and run it.
#
# Settings, in ~/.config/media-magic/config (the config of rip.sh):
#   DVD_UPLOAD       where ~/DVDs goes: host:path, or a local path.
#   DVD_UPLOAD_SSH   the ssh command, if the identity file is not in ~/.ssh/config.

export TROGDIR="${TROGDIR:-$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd )}"
export TROGNAME="${TROGNAME:-rip}"
source "$TROGDIR/rip-utils.sh"       # DVDS, CDS and the config
source "$TROGDIR/dvd-utils.sh"       # dvd_busy, dvd_copied, dvd_damaged, dvd_links, dvd_name, dvd_queued

DVD_UPLOAD="${DVD_UPLOAD:-media@truenas.1605:/mnt/disk-pool/media-dataset/data/DVDs}"
DVD_UPLOAD_SSH="${DVD_UPLOAD_SSH:-ssh}"

#──────────────────────────────( on the server )───────────────────────────────

# Print one line for a disc: LABEL DONE VOL DVDMD5 NAME TITLES, tab separated.
# DONE is 1 if the copy is done. TITLES are those to transcode: 1,2,5.
function dvd_summary {
    local ids info="$DVDS/by-label/$1/info"
    ids="$( (source "$info/vars.sh"; printf '%s\t%s' "$ID_VOL" "$ID_DVDMD5") 2>/dev/null)"
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$(dvd_copied "$1" && echo 1 || echo 0)" "${ids:-$'\t'}" \
        "$(dvd_name "$1")" "$(cut -f1 "$info/titles.tsv" 2>/dev/null | paste -sd, -)"
}

# dvd_summary for every disc.
function dvd_summaries {
    local d
    for d in "$DVDS"/by-label/*/; do d="${d%/}"; dvd_summary "${d##*/}"; done
}

# Print the files Jellyfin wrote beside a media link that is gone: NAME.nfo,
# NAME.trickplay, NAME-thumb.jpg, whose NAME.mkv is not there.
function jellyfin_orphans {
    local b f
    (
        cd "$DVDS" || exit 1
        find jellyfin* \( -name '*.nfo' -o -name '*.trickplay' -o -name '*-thumb.jpg' \) -prune -print 2>/dev/null \
            | while IFS= read -r f; do
                b="${f%.nfo}" b="${b%.trickplay}" b="${b%-thumb.jpg}"
                [[ "${f##*/}" == @(movie|tvshow|season).nfo || -e "$b.mkv" ]] || echo "$f"
            done | LC_ALL=C sort
    )
}

# Print the broken links outside by-label.
function broken_links {
    (cd "$DVDS" && find . -mindepth 1 \( -path ./by-label -o -path './work-*' \) -prune -o -xtype l -printf '%P\n' \
        | LC_ALL=C sort)
}

# Print the names in the DVD folder that are not by-<idtype>/ or jellyfin*/.
function other_folders {
    (cd "$DVDS" && ls -1A | grep -vxE 'by-[a-z0-9]+|jellyfin.*')
}

# The functions that on_server defines on the server, beside its command.
SERVER_FUNCTIONS=(dvd_copied dvd_name dvd_links dvd_summary dvd_summaries jellyfin_orphans broken_links other_folders)

# on_server CODE   Run bash code in the DVD folder on the server, with DVDS set to
# it and SERVER_FUNCTIONS defined. Standard input goes to CODE.
function on_server {
    local code
    code="$(declare -f "${SERVER_FUNCTIONS[@]}"); DVDS=\"\$PWD\"; $1"
    if [[ "$DVD_UPLOAD" =~ ^([^/:]+):(.*)$ ]]; then
        $DVD_UPLOAD_SSH "${BASH_REMATCH[1]}" "cd $(printf %q "${BASH_REMATCH[2]}") && bash -c $(printf %q "$code")"
    else
        (cd "$DVD_UPLOAD" && bash -c "$code")
    fi
}

#─────────────────────────────────( upload )───────────────────────────────────

# upload_dvd LABEL SERVER_LINKS   Upload one disc and its links. SERVER_LINKS is a
# file of the links on the server, as dvd_links "" prints them.
function upload_dvd {
    local folder="$DVDS/by-label/$1" label="$1" rv=0 tmp
    local rsync=(rsync -aHUXP -e "$DVD_UPLOAD_SSH")
    tmp="$(mktemp -d)" || return 1

    dvd_links "$label" >"$tmp/local"
    gawk -F'\t' -v label="$label" 'index($2 "/", "/by-label/" label "/")' "$2" >"$tmp/server"

    # Links into this disc that the ripping box does not have, or has with another target.
    LC_ALL=C comm -23 "$tmp/server" "$tmp/local" | cut -f1 | tr '\n' '\0' >"$tmp/stale"
    if [[ -s "$tmp/stale" ]]; then
        # Removed only while still a link into this disc. Empty folders go too.
        on_server "while IFS= read -r -d '' f; do
                [[ -L \"\$f\" && \"\$(readlink \"\$f\")/\" == */by-label/$label/* ]] || continue
                rm -f -- \"\$f\" && echo \"Removed from the server: \$f\"
                rmdir -p --ignore-fail-on-non-empty \"\${f%/*}\" 2>/dev/null
            done; true" <"$tmp/stale" || rv=1
    fi

    on_server "mkdir -p by-label" || rv=1
    "${rsync[@]}" --delete "$folder/" "$DVD_UPLOAD/by-label/$label/" || rv=1

    # A link path that another disc has on the server is left to it.
    gawk -F'\t' 'ARGIND == 1 { other[$1] = $2; next }
        $1 in other && other[$1] != $2 { print "Not uploaded, another disc has it on the server: " $1; next }
        { print $1 > "/dev/stderr" }' \
        <(LC_ALL=C comm -23 "$2" "$tmp/server") "$tmp/local" 2>"$tmp/send"
    "${rsync[@]}" --ignore-existing --files-from="$tmp/send" "$DVDS/" "$DVD_UPLOAD/" || rv=1

    rm -rf "$tmp"
    return $rv
}

# remove_uploaded LABEL   Remove a disc and its links from this ripping box, if the server
# has the same, and the ripping box needs it no more. Returns 1 if it was kept.
function remove_uploaded {
    local diff folder="$DVDS/by-label/$1" label="$1" link
    if dvd_queued "$label"; then echo "Kept on this ripping box: $label still has titles to transcode"; return 1; fi
    if dvd_busy "$label"; then echo "Kept on this ripping box: $label is being copied or transcoded"; return 1; fi
    if dvd_damaged "$label"; then
        echo "Kept on this ripping box: $label is damaged, and can be read again (rip.sh --damaged)"; return 1
    fi
    # A dry run that would change nothing: the server has the same files.
    diff="$(rsync -aHX -n -i --delete -e "$DVD_UPLOAD_SSH" "$folder/" "$DVD_UPLOAD/by-label/$label/" 2>&1)"
    if [[ $? -ne 0 || -n "$diff" ]]; then
        echo "Kept on this ripping box: the server does not have all of $label yet"; return 1
    fi
    while IFS=$'\t' read -r link _; do
        rm -f -- "$DVDS/$link" && rmdir -p --ignore-fail-on-non-empty "$DVDS/${link%/*}" 2>/dev/null
    done < <(dvd_links "$label")
    rm -rf -- "$folder" && echo "Removed from this ripping box: $label"
}

# upload_dvds REMOVE [LABEL...]   Upload the given discs, or every disc whose copy
# is done. REMOVE is 1 to remove each from this ripping box after its upload.
function upload_dvds {
    local label labels=() links remove="$1" rv=0
    shift
    if (( $# )); then
        labels=("$@")
    else
        for label in "$DVDS"/by-label/*/; do
            label="${label%/}" label="${label##*/}"
            dvd_copied "$label" && labels+=("$label")
        done
    fi
    links="$(mktemp)" || return 1
    on_server 'dvd_links ""' >"$links" || { echo "Can not reach $DVD_UPLOAD"; rm -f "$links"; return 1; }
    for label in "${labels[@]}"; do
        if ! dvd_copied "$label"; then echo "Not uploaded: $label is not a finished copy"; rv=1; continue; fi
        echo "== $label  $(dvd_name "$label")"
        if upload_dvd "$label" "$links"; then
            (( remove )) && remove_uploaded "$label"
        else
            echo "Upload of $label failed. It is kept on this ripping box."; rv=1
        fi
    done
    rm -f "$links"
    return $rv
}

#─────────────────────────────────( report )───────────────────────────────────

# report_issues   Write a bash script: the issues on the server, as comments,
# each followed by the commands that fix it.
function report_issues {
    local dir server tmp
    tmp="$(mktemp -d)" || return 1
    on_server 'dvd_links ""' >"$tmp/s.links" || { echo "Can not reach $DVD_UPLOAD" >&2; rm -rf "$tmp"; return 1; }
    on_server dvd_summaries >"$tmp/s.discs"
    on_server jellyfin_orphans >"$tmp/s.orphans"
    on_server other_folders >"$tmp/s.other"
    on_server broken_links >"$tmp/s.broken"
    dvd_links "" >"$tmp/b.links"
    dvd_summaries >"$tmp/b.discs"

    if [[ "$DVD_UPLOAD" =~ ^([^/:]+):(.*)$ ]]; then
        server="${BASH_REMATCH[1]}" dir="${BASH_REMATCH[2]}"
    else
        server= dir="$DVD_UPLOAD"
    fi
    cat <<EOF
#!/bin/bash
# Made by sync.sh --remote-report-on-issues on $(date '+%F %T'), on $(hostname),
# for ${server:+$server:}$dir
#
# Each issue the server has is described in comments, and the commands that fix
# it follow. Read it, delete what is not to be done, then run it: bash FILE
# Files Jellyfin wrote beside a removed link are left, unless an issue names them.

set -u
SERVER=$(printf %q "$server") DIR=$(printf %q "$dir")
# on_server COMMAND ARGS...   Run one command in the DVD folder on the server.
function on_server {
    if [[ -n "\$SERVER" ]]; then $DVD_UPLOAD_SSH "\$SERVER" "cd \$(printf %q "\$DIR") && \$(printf '%q ' "\$@")"
    else (cd "\$DIR" && "\$@"); fi
}
# remove_disc LABEL   Remove a disc's folder from the server, and every link into it.
function remove_disc {
    on_server find . -mindepth 1 \\( -path ./by-label -o -path './work-*' \\) -prune -o -type l \\
        \\( -lname "*/by-label/\$1" -o -lname "*/by-label/\$1/*" \\) -print -delete
    on_server rm -rf -- "by-label/\$1"
}
EOF

    gawk -F'\t' -v sync="$TROGDIR/sync.sh" '
        function q(s) { gsub(/\047/, "\047\\\047\047", s); return "\047" s "\047" }
        function issue(t) { printf "\n#%s\n# %s\n", "=======================================================", t }
        function about(l) { return l "  " vol[l] (name[l] != "" && name[l] != vol[l] ? ", " name[l] : "") }
        FILENAME ~ /s\.discs$/ { s[$1] = 1; done[$1] = $2; vol[$1] = $3; md5[$1] = $4; name[$1] = $5
                                 n = split($6, t, ","); for (i = 1; i <= n; i++) want[$1, t[i] + 0] = 1; next }
        FILENAME ~ /b\.discs$/ { b[$1] = 1; bdone[$1] = $2
                                 if (!($1 in s)) { vol[$1] = $3; md5[$1] = $4; name[$1] = $5 }; next }
        FILENAME ~ /b\.links$/ { blink[$1] = $2; next }
        FILENAME ~ /s\.links$/ {
            if (!match($2, /by-label\/([^/]+)(\/[^\/]+\/[^\/]+-t([0-9]+)\.mkv)?$/, m)) next
            if ($1 ~ /^jellyfin/) jlinks[m[1]]++
            if (m[1] in b && blink[$1] != $2) { stale[m[1]] = stale[m[1]] "\n" $1; nstale++ }
            else if (!(m[1] in b) && m[3] != "" && (m[1] in s) && !((m[1], m[3] + 0) in want))
                unwanted[m[1]] = unwanted[m[1]] "\n" $1 "\t" m[3] + 0
            next }
        FILENAME ~ /s\.other$/   { other[++nother] = $0; next }
        FILENAME ~ /s\.broken$/  { broken[++nbroken] = $0; next }
        FILENAME ~ /s\.orphans$/ { orphan[++norphan] = $0; next }
        END {
            n = asorti(s, labels)
            for (i = 1; i <= n; i++) { l = labels[i]; if (done[l]) continue
                issue("A copy that is not done: " about(l))
                if (bdone[l]) {
                    print "# This ripping box has it done. The next upload replaces it:"
                    print q(sync) " --upload " q(l)
                } else if (l in b) {
                    print "# This ripping box has it too, and is still copying it, or the copy failed."
                    print "# Copy it again, or remove it from the server:"
                    print "# remove_disc " q(l)
                } else {
                    print "# No ripping box has it. Copy the disc again, or remove it from the server:"
                    print "remove_disc " q(l)
                } }
            for (l in vol) if (name[l] != "") { k = name[l]; same[k] = same[k] " " l; cnt[k]++; svol[k, vol[l]]++ }
            for (l in vol) if (md5[l] != "") dcnt[md5[l]]++
            for (k in cnt) if (cnt[k] > 1) {
                m2 = split(substr(same[k], 2), a, " "); asort(a); clash = 0
                for (i = 1; i <= m2; i++) if (svol[k, vol[a[i]]] > 1 || dcnt[md5[a[i]]] > 1) clash = 1
                if (!clash) continue
                issue("One name and one volume label on several discs: " k)
                print "# A set with no disc numbers, or one disc copied twice. Find which disc is"
                print "# which (the extras, a second part), and set it with rip.sh --choose on the ripping box"
                print "# that has it. A disc copied twice has the same DVDMD5; remove one with remove_disc."
                for (i = 1; i <= m2; i++)
                    printf "#   %s  %s  DVDMD5 %s  %s%s\n", a[i], vol[a[i]], md5[a[i]],
                        ((a[i] in b) ? "on this ripping box" : "on the server only"),
                        ((dcnt[md5[a[i]]] > 1) ? "  SAME DVDMD5 AS ANOTHER" : "") }
            for (i = 1; i <= n; i++) { l = labels[i]; if ((l in b) || !done[l]) continue
                issue("On the server, not on this ripping box: " about(l))
                print "# Removed from this ripping box after an upload, or copied on another ripping box."
                print "# Nothing to do, unless no ripping box has it any more and it is not wanted."
                if (!jlinks[l]) print "# It has no Jellyfin links: Jellyfin does not show it."
                print "# remove_disc " q(l) }
            for (i = 1; i <= n; i++) { l = labels[i]; if (!(l in stale)) continue
                issue("Links into " about(l) " that this ripping box does not have")
                print "# Left from an earlier name or choice. The next upload of this disc removes them too."
                m2 = split(substr(stale[l], 2), a, "\n")
                for (j = 1; j <= m2; j++) print "on_server rm -f -- " q(a[j]) }
            for (i = 1; i <= n; i++) { l = labels[i]; if (!(l in unwanted)) continue
                issue("Links to titles that are not transcoded any more: " about(l))
                print "# The disc is on the server only. Its info/titles.tsv does not have these titles."
                m2 = split(substr(unwanted[l], 2), a, "\n")
                for (j = 1; j <= m2; j++) {
                    split(a[j], p, "\t"); print "on_server rm -f -- " q(p[1]) "   # title " p[2] } }
            for (i = 1; i <= n; i++) { l = labels[i]; if (!done[l] || !(l in b) || jlinks[l]) continue
                issue("No Jellyfin links: " about(l))
                print "# Jellyfin does not show this disc. Check its info/report.md on this ripping box. If it is"
                print "# named and transcoded, make the links, then upload it:"
                print "# rip.sh --jellyfin " q(l) " && " q(sync) " --upload " q(l) }
            if (nbroken) { issue("Broken links: their target is not on the server")
                for (i = 1; i <= nbroken; i++) print "on_server rm -f -- " q(broken[i]) }
            if (nother) { issue("Folders that belong to a ripping box, not the server")
                print "# The queue, work and temporary folders of a ripping box."
                print "# An upload of all of ~/DVDs put them here."
                for (i = 1; i <= nother; i++) print "on_server rm -rf -- " q(other[i]) }
            if (norphan) { issue("Jellyfin files whose media link is gone")
                print "# Jellyfin wrote them beside a link that was removed or renamed later."
                for (i = 1; i <= norphan; i++) print "on_server rm -rf -- " q(orphan[i]) }
            if (nbroken || norphan || nstale) { issue("Empty folders left in jellyfin*/ by the commands above")
                print "on_server find jellyfin jellyfin-medium -mindepth 1 -type d -empty -delete" }
            print "\n# End of the issues."
        }' "$tmp/s.discs" "$tmp/b.discs" "$tmp/b.links" "$tmp/s.links" "$tmp/s.other" "$tmp/s.broken" "$tmp/s.orphans"
    rm -rf "$tmp"
}

#─────────────────────────────────────( main )─────────────────────────────────────
# Only when run, not when sourced (the tests source it).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    action=upload
    case "$1" in
        --upload)                    shift ;;
        --remove-local-after-upload) action=remove; shift ;;
        --remote-report-on-issues)   action=report; shift ;;
        -h|--help)                   sed -n '3,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
        -*)                          echo "Unknown option: $1. See sync.sh --help" >&2; exit 2 ;;
    esac
    case "$action" in
        upload) upload_dvds 0 "$@" ;;
        remove) upload_dvds 1 "$@" ;;
        report) report_issues ;;
    esac
fi
