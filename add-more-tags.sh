#!/bin/bash
for folder in "$@"; do

    metaflac \
        --remove-tag=ALBUM_ARTIST    --remove-tag=ALBUMARTIST --remove-tag=ALBUMARTIST_CREDIT \
        --remove-tag=ALBUMARTISTSORT --remove-tag=ALBUMARTISTS \
        --remove-tag=DISCNUMBER --remove-tag=TOTALDISCS \
        "$folder"/flac-cd/*.flac "$folder"/flac-tracks/flac/*/*/*.flac
    metaflac --import-tags-from="$folder"/info/more.tags "$folder"/flac-cd/*.flac "$folder"/flac-tracks/flac/*/*/*.flac 
    for f in "$folder"/flac-cd/*.flac "$folder"/flac-tracks/flac/*/*/*.flac; do
        echo
        echo "$f"
        echo =======
        metaflac --show-all-tags "$f"
    done

done

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
