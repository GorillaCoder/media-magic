# media-magic

## DVDs

Implemented in `rip.sh`, which carries the same text as a comment.

```text
Track every id a DVD has, as is done for CDs. Ids are labelled IDTYPE:ID, as for
CDs, even where only one type exists, so more types can be added later.

  DVDID:  disc id, the CRC64 hash Windows uses. Names the main folder.
  VOL:    volume label, up to 32 characters. NOT unique: discs can share one.
  DVDMD5: libdvdread disc id (MD5 of the IFO files), as reported by lsdvd.
  UUID:   filesystem UUID.
  VSID:   volume set id.
  POS:    point of sale code from the disc header. Usually empty.

The volume number (2of4) is not an id. It only tells apart the names of discs
in a set, as in by-vol/LABEL-2of4.

~/DVDs/by-label/DVDID:<id>/    the main copy
    info/                      ids (vars.sh), tool output, report.md
    log/                       logs
    bin/                       vobcopy mirror of the disc
    HandBrake-<REZ>/           transcoded copies, one .mkv per movie or episode
~/DVDs/by-<idtype>/<id>        symlinks to the main copy, one folder per id type

~/DVDs/queue/<REZ>             titles waiting to be transcoded, one file per REZ,
                               one "label<TAB>title<TAB>seconds" line per title

One transcode runs at a time, in the background. Before each one the queues are
checked in order: MEDIUM first, then FULL, then LOW.

Subtitles: FULL keeps every language, MEDIUM keeps English only, LOW has none.
They are separate tracks, never burned in, default or forced. HandBrake misreads
the times of some discs' picture subtitles, so ffmpeg always copies those from
bin/ instead. Closed captions come from HandBrake.

~/DVDs/jellyfin/Movies/TITLE (YEAR)/TITLE (YEAR).mkv         symlinks to the FULL
    extras/Title NN.mkv                                      copies, following
~/DVDs/jellyfin/Shows/TITLE (YEAR)/Season NN/TITLE SnnEnn.mkv  jellyfin's rules

Titles and years are looked up in Wikidata, which is open data. The result is in
info/media.conf. To correct it use --choose, or edit it and run --jellyfin.
Links are made by jellyfin_dvd; another player gets its own function like it.

Every title is guessed to be a movie, episode, extra, audio-only or skip, from
its length and the season in the volume label. Audio-only extras are recognised
by a frozen picture. A title can also be chosen to be a trailer.

    info/guess.tsv             what rip.sh guessed, and why
    info/choices.tsv           what the user chose instead. Never overwritten.
    info/titles.tsv            the titles to transcode, made from those two
    info/report.md             the decisions, the reasons, any problems, and the
                               rip.sh --choose commands to decide otherwise

Folders are named <transcoder>-<REZ> so other transcoders can be added later.
Everything is mkv. Content is H.265; low quality resolutions are AV1.

  FULL:   as high quality as possible. H.265, original audio (AC3 etc.) kept.
  MEDIUM: target 500MB for a 2 hour movie. 10 bit H.265 at source resolution,
          letterbox bars cropped, primary audio track only, AAC 128kbps.
          Raise crf and use preset slow only if that shrinks it significantly.
  LOW:    target 100MB for a 2 hour movie, for phones. AV1, --maxHeight 360,
          48kbps Opus, 2 pass average bitrate (-b) instead of crf.

```
