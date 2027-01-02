# media-magic

## Responses

Use ASD-STE100, Simplified Technical English, when you respond.

Do not apologize. If the user is correct, continue. If the user is wrong, explain why.

Do not be overly agreeable. If you disagree, say so and why. If the answer has more nuance than
"yes" or "no", give the nuance.

## Code style

Code and Markdown files' lines are at most 120 characters long.

When one command declares, sets or unsets several variables (local, unset, export ...), list them in sorted order. If
one value uses another, use a separate command for each, in the order the values need.

The vim modeline (`# vim:ft=bash:...`) is the last line of a file, after a blank line, not the second line.

## DVDs

Implemented by `rip.sh`, which sources `dvd-utils.sh`. `dvd-utils.sh` carries the same text as a comment.

```text
Track every id a DVD has, as is done for CDs. Ids are labelled IDTYPE:ID, as for
CDs, even where only one type exists, so more types can be added later.

  DVDID:  disc id, the CRC64 hash Windows uses. Names the main folder.
  VOL:    volume label, up to 32 characters. NOT unique: discs can share one.
  DVDMD5: libdvdread disc id (MD5 of the IFO files), as reported by lsdvd.
  UUID:   filesystem UUID.
  VSID:   volume set id.
  POS:    point of sale code from the disc header. Usually empty.

The volume number (2of4) is not an id. It only tells apart the names of discs in a set, as in by-vol/LABEL-2of4.

~/DVDs/by-label/DVDID:<id>/    the main copy
    info/                      ids (vars.sh), tool output, report.md
    log/                       logs
    bin/                       dvdbackup mirror of the disc
    HandBrake-<REZ>/           transcoded copies, one .mkv per movie or episode
~/DVDs/by-<idtype>/<id>        symlinks to the main copy, one folder per id type

Before copying, 20 spots of the disc are read, and a badly damaged disc is refused (DVD_SKIP_CHECK=1 copies it
anyway). Existing mounts are never trusted. A copy is deleted if the disc was swapped while it was being made.
A copy is refused if a NAV pack in it is not at the block number it holds.

dvdbackup must be the fixed build in ~/bin (~/repositories-3rd-party/dvdbackup, branch media-magic). Debian's 0.4.2-5
writes blocks in the wrong place after a skip in VTS_nn_2.VOB and later, ends a file short, and can loop forever.

dvdbackup skips a block it can not read, and leaves zeros in its place. Copy protection puts such blocks where no
player goes, so a skipped area is damage only if libdvdnav plays it. A movie or episode more than 3% damaged
(DVD_DAMAGE_MAIN), or another title more than 5% (DVD_DAMAGE_OTHER), is not transcoded. Insert a damaged disc again,
cleaned, or another copy of it, and its damaged title sets are read again: the blocks read now replace the zeros, and
the titles that change are transcoded again. The first copy skips ever more blocks past an area it can not read
(dvdbackup -S), so a damaged disc takes hours, not days. Reading it again tries every block.

    info/skipped.tsv           the areas dvdbackup skipped, and what plays them
    info/damage.tsv            the damaged titles. Only there while there are any.

--damaged lists the damaged discs and titles, and whether they are transcoded.

~/DVDs/queue/<REZ>             titles waiting to be transcoded, one file per REZ,
                               one "label<TAB>title<TAB>seconds" line per title

One transcode runs at a time, in the background. Before each one the queues are checked in order: MEDIUM first, then
FULL, then LOW.
A single transcoder does them, started when needed; its pid is in ~/DVDs/queue/transcoder.pid. It is dvd-transcode.sh,
which after each title runs itself again with exec, so the newest code does the next one.
While ~/DVDs/queue/transcode.pause is there, the transcoder stops after the title it is on, and starts no other.
Delete it to continue: the next disc queued, or --transcode, starts the transcoder again.
--status shows what is being copied, how far along it is, and the queue in order.

Subtitles: FULL keeps every language, MEDIUM keeps English only, LOW has none.
They are separate tracks, never burned in, default or forced. HandBrake misreads the times of some discs' picture
subtitles, so ffmpeg always copies those from bin/ instead. Closed captions come from HandBrake.

~/DVDs/jellyfin/Movies/TITLE (YEAR)/TITLE (YEAR).mkv         symlinks to the FULL
    extras/Title NN.mkv                                      copies, by its rules
    TITLE (YEAR) - partN.mkv, extras/Extra N-NN.mkv          a movie on several discs
~/DVDs/jellyfin/Shows/TITLE (YEAR)/Season NN/TITLE SnnEnn NAME.mkv
~/DVDs/jellyfin-medium/                    the same, with links to the MEDIUM copies

What a disc holds (a movie, several movies, or episodes) is found in this order.
All of these are open data:
  1. TheDiscDb, by DVDMD5. It can also say what each title is.
  2. Wikidata and TVmaze, by the name in the volume label. The kind whose length
     fits the titles wins. TVmaze also has the names of episodes.
  3. The lengths of the titles alone.
If these do not say which episodes it holds, the names TVmaze has are looked for in the menus of the disc
(dvdunauthor, tesseract). If it holds several unknown movies, their names are looked for there too, but only suggested
in report.md.
A database that can not be reached is left out, and report.md says so. If none can be, the name in the volume label is
used, marked as not sure.
The result is in info/media.conf. To correct it use --choose, or edit it and run --jellyfin. --choose LABEL name
movie|show "NAME (YEAR)" needs no database. Links are made by jellyfin_dvd; another player gets its own function like
it.

Every title is guessed to be a movie, episode, extra, audio-only or skip, from those, its length and the season in the
volume label. Audio-only extras are recognised by a frozen picture. A title can also be chosen to be a trailer.
Trailers and skipped titles are not transcoded.
A chapter can be chosen as a title of its own, as 3.1 for chapter 1 of title 3, when one title holds several
episodes. An episode can be given its number: --choose LABEL title 3.1 episode S01E14 "NAME". A chapter is transcoded
from split/LABEL-t03c01.mkv, a copy of it with the streams unchanged, if there is one, otherwise from bin/. Its copies
are named -t03c01.mkv.

    info/known.tsv             what TheDiscDb says each title is, if anything
    info/found.tsv             what Wikidata and TVmaze found for the name
    info/menu.tsv              the text in the menus, if it was needed
    info/unreachable           the databases the last lookup could not reach
    info/guess.tsv             what rip.sh guessed, and why
    info/choices.tsv           what the user chose instead. Never overwritten.
    info/titles.tsv            the titles to transcode, made from those two
    info/report.md             the decisions, the reasons, any problems, and the
                               rip.sh --choose commands to decide otherwise

Folders are named <transcoder>-<REZ> so other transcoders can be added later. Everything is mkv. Content is H.265; low
quality resolutions are AV1.

  FULL:   as high quality as possible. H.265, original audio (AC3 etc.) kept.
  MEDIUM: a compromise: no size target. 10 bit H.265 at source resolution,
          crf 28, preset medium, one pass. Letterbox bars cropped, primary
          audio track only, AAC 128kbps.
  LOW:    target 100MB for a 2 hour movie, for phones. AV1, --maxHeight 360,
          48kbps Opus, 2 pass average bitrate (-b) instead of crf.

```

## Permissions

Claude may run read-only commands without asking:

- Commands that only read files under ~/Projects/media-magic, ~/DVDs and ~/CDs, such as grep, awk, sed (without -i),
  cat, ls, find, du, ffprobe, mediainfo.
- Commands that only check the state of the system and its devices, such as ps, pgrep, journalctl, wodim, findmnt,
  udevadm info, lsblk, df, uptime, and rip.sh --status.
- Reading the disc in the drive (lsdvd, dd, ffprobe and the like), but not while a copy is running or a disc is being
  swapped.

Anything that changes a file, starts or stops a process, or changes the drive (eject, mount) still needs asking first.
