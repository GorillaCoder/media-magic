# To Do

## Give back to the external databases

Upload any info we have that they lack, to improve their coverage.

- TheDiscDb (<https://github.com/TheDiscDb/data>): discs it does not have, or has without a `GlobalDiscId` (the same id
  as our `DVDMD5`). For example
  *It Happened One Night*, `DVDMD5:7efe61a2cc8aa2121dc6697871898020`.
- Wikidata and TVmaze: missing titles, years, lengths and episodes.
- Automatic Ripping Machine's database, which is looked up by `DVDID`.

Check first what each one accepts, and under which licence.

## Make rip.sh resilient to losing an external database

rip.sh uses TheDiscDb, Wikidata and TVmaze, which may stop working in the future. It now continues with whichever of
them it can reach, or else with the name in the volume label, and `--choose LABEL name` needs none of them. Still to do:

- Keep a local copy of TheDiscDb's DVD data, which its MIT licence allows.

## Notice when a copy is stuck

vobcopy retries an unreadable spot forever: it hung for over an hour on one spot of *Holiday Inn*. Stop the copy if it
makes no progress for some minutes, and say so.

## Continue an unfinished DVD copy

A copy that stops before it ends is now thrown away, and the next copy starts from the beginning. Continue it from where
it stopped instead, whatever stopped it:

- A sleep. On 2026-12-31 the laptop went to sleep on battery (idle suspend) during the copy of `APOLLO69`. On resume the
  USB drive was reset, and every read after that failed, probably because the drive forgot the CSS authentication.
  dvdbackup -S padded the rest of `VTS_02` with zeros, so 56% of the film was recorded as damage. Inserting the disc
  again repaired it, but only because the user noticed.
- An eject, a kill or a crash. The same day the copy of `A_NIGHT_AT_THE_MUSEUM_D1_FF` took too long on a damaged area,
  and the disc was ejected after 2.5 hours. The 5 GB already copied was deleted.

Do not stop the computer from sleeping (`systemd-inhibit --what=sleep:idle`): if the power cable comes off, the copy
drains the battery and the laptop may go down hard.

- Detect a sleep: after the copy, look for `PM: suspend exit` in `journalctl -k --since START`. Then continue at once,
  with the disc still in the drive and the same DVDID.
- Keep an unfinished copy. `copy_dvd` now deletes it (`rm -rf "$WORK_FOLDER/bin/$DVD_ID"   # an unfinished copy`). Keep
  it when the same DVDID comes back, and continue it.
- Keep the old logs. A new copy now writes over `log/dvdbackup.log`, which lost the record of where the first Museum
  copy stopped and what it skipped. Use a new log for each run (e.g. `dvdbackup-2.log`), or one that only grows.
- Know where it stopped: put the time on each line of the dvdbackup log, so the last block written before the stop, or
  before the sleep, is known.
- Continue from that block, not from the start of the title set or the disc. This probably needs a new dvdbackup option
  in the fork, such as `--from=BLOCK`, `--continue` or `--resume`. Design to be discussed.
- Areas skipped before the stop stay zeros and are in skipped.tsv. A repair can still read them again later.
- Until then, after a sleep, the fallback is `repair_dvd` on the title sets copied after the sleep. It reads each whole
  title set again.

## Clean up after failed rips

A rip that fails early leaves its `~/DVDs/work-NNN` folder behind on purpose, so that the failure can be examined later.

- When rip.sh starts, offer to delete those older than 30 days. Always ask first.
- Save the reason for the failure in the folder's `log/`. For DVDs it is now only shown in the terminal.

## Retry when lsdvd can not read a disc

One failed read is enough to reject a disc, as happened to one labelled `CANT_TAKE_IT_WITH_YOU` on 2026-12-20 ("Invalid
IFO for title 2"). Try again, and if that fails too, suggest cleaning the disc or trying another drive.

## Identify discs whose label has no spaces

Nothing is found for a label such as `MRDEEDSGOESTOTOWN`. Perhaps look for the title in the disc menu, which is now read
only for shows and for discs with several movies.

## Report the dvdbackup bugs, and send the fixes

Debian's dvdbackup 0.4.2-5 (Ubuntu 26.04 has 0.4.2-5build1, a rebuild) makes wrong copies when it skips blocks. No one
has reported these bugs:

- After a skip in `VTS_nn_2.VOB` or later, it seeks to the block number in the whole title set, not in the part, and
  writes the rest of the part far past its end. This affects `-r b`, `-r m` and `-r B`. It came with
  `0001-Use-lseek-rather-than-writing-zeroes.patch`.
- When the last blocks of a file are skipped, the file ends short. Same patch.
- With `-r B`, each good read during the search is counted twice, so the file ends that many blocks short, and those
  blocks are never read. It came with `0002-Implement-binary-search-for-skipping-over-bad-data.patch`.
- With `-r B`, an error at block 0 of a file breaks the search, and good blocks are lost. Same patch.

One related bug is reported: `-r B` can loop forever on one block,
[LP #2163186](https://bugs.launchpad.net/ubuntu/+source/dvdbackup/+bug/2163186) (Ubuntu, 2026-08-10, still New). The
same fix corrects it.

The bugs are in Debian's patches, not in upstream (Launchpad), which has neither the seek nor `-r B`. So report them to
Debian, and add a comment with the fix on
LP #2163186.

- Debian bugs: <https://bugs.debian.org/cgi-bin/pkgreport.cgi?src=dvdbackup>.
  #810641 added `-r B`; #1016917 asks for better read error handling, but
  describes neither bug.
- Debian packaging: <https://salsa.debian.org/debian/dvdbackup>, for merge requests that add the fixes to
  `debian/patches/`.
- The fixes are in `~/repositories-3rd-party/dvdbackup`, one branch each, made from `debian-0.4.2-5` (upstream `main`
  plus the Debian patches):
  `fix-part-seek` and `fix-binary-search`. `media-magic` merges both, and is
  the build in `~/bin`.
- To show the bugs, run `DVDCopyBlocks` alone with a fake `DVDReadBlocks` that fails on chosen blocks and writes each
  good block with its own number. The Debian code failed 6 of 8 cases (2 loop forever); the merged fixes pass all.
- One limit stays with `-r B`, by design: two bad areas in one 512-block read skip the good blocks between them. Mention
  it, but it is not a bug.

## Explore: our own disc database (a separate project)

Consider creating a database that others can use over the web.

- Several APIs: JSON REST, and a simple GET by any id, disc name, etc.
- It must handle multiple pressings, and multiple ids, for the same content.

## Test the Jellyfin "/" library bug with 12.4

Adding a library with the folder `/` sent Jellyfin 10.11.8 into endless crashes. Check if 12.4 does the same, then
finish and post the bug report.

- Steps and a throwaway container: `~/Services/jellyfin-bugtest/README.md`
- Draft reports: `bug-report.md` and `bug-report-2.md` in `~/Services/jellyfin-linuxserver/`. The second is only worth
  posting if 12.4 also loses the root mark (`IsRoot`).
- Afterwards, delete `~/Services/jellyfin-linuxserver/crash.log` (1.5 GB).

## Upgrade Jellyfin

It runs 10.11.8, set in `~/Services/jellyfin-linuxserver/compose.yaml`.

- First to 10.11.11, the last 10.11 version.
- Later to 12.x. There are reports of trouble after that upgrade, so read the release notes and open issues first.
- Before each, stop Jellyfin and back up all of
  `~/.config/jellyfin-linuxserver/config`.

## Add to the status report (`rip.sh --status`)

- How far along the current encode is, as a percentage. `rip.sh` now throws away the progress that HandBrake prints, so
  it would have to be kept somewhere.
- When the current title, and the whole queue, should finish, from the speed so far and the lengths of the titles
  waiting.
- CDs being ripped. It only shows DVDs now.

## Name the audio tracks

In the .mkv copies, audio tracks have only a language, so Jellyfin shows a commentary as one more "English" track.
Apollo 13 (`DVDID:21595b0be04eba71`) title 1 has `en fr es en en`: the last two are the commentaries by Ron Howard and
by Jim and Marilyn Lovell. lsdvd already saves `content: Comments1` and `Comments2` for them in `info/titles.json`.

- Name each track in the FULL copy, e.g. "Commentary: Ron Howard", and mark commentaries with the Matroska
  `flag-commentary`.
- Find what each track is: the DVD's own audio code (the IFO says whether a track is a commentary; lsdvd shows it as
  `content`), then TheDiscDb if it says, then `--choose LABEL title N audio N "NAME"`. Show the tracks in report.md.
- MEDIUM keeps only the primary track. Make sure a commentary is never chosen as that track.

## Tasks that know their version (CDs and DVDs)

Each stage of a rip should be a task with its own marker, so that a retry redoes only what failed, and a changed or new
task is redone on every disc without redoing the rest. Today the markers (`.done`, or a file that exists) say a stage
was done, but not by which version of the code.

- One marker per task holding its version, e.g. `info/.done-ids` containing `2`. A task runs when its marker is missing
  or older than the version in the code. Bump the version when the task changes.
- Dependencies between tasks, so redoing one redoes those that use its result:
  new ids mean looking the disc up again.
- Tasks that work from the copy in `bin/` must not need the disc. Several ids (DVDID, DVDMD5, volume number) can be read
  from `bin/`, so a new id type need not wait for the disc.
- Fix `info/.done`: once it exists `vars.sh` is never written again, so discs already ripped never get a new id type.
- Resume a failed copy file by file: keep the VOBs already complete, copy only the rest. Now vobcopy starts the whole
  copy again.
- Running tasks in parallel gains little: one drive, and one encode at a time on purpose. Perhaps the database lookups.

## Queue CD processing after the copy

Now `rip_cd` does everything in the foreground: after the disc is copied to `flac-cd/` and ejected, it splits the
tracks, tags them with beets and links them for Jellyfin before it waits for the next disc. Only the copy needs the
disc, so the rest could go to a queue, as DVD transcoding does, and the next CD could be loaded at once.

- Queue each CD after `flac-cd/.done`, and let a background worker do the rest, like the DVD transcoder (single worker,
  pid file, exec itself after each job).
- Perhaps break it into subtasks with their own queues and priority, as DVDs have MEDIUM, FULL and LOW: split tracks,
  tag, Jellyfin links, later other formats (e.g. a lossy copy for phones).
- `beet import --autotag` asks questions, so it runs in the foreground, as its own queue: the background worker adds
  each split CD to a beet import queue. The user runs a task, e.g. `rip.sh --process-beet-import-queue`, that imports
  the queued CDs one after another, in the terminal. The user can stop it whenever they wish; the rest stays queued. A
  CD leaves this queue only when its import is done, and then goes on to the Jellyfin queue (later perhaps others).
- Show the CD queue in `rip.sh --status` (already in the status report item).
- Tie in with "Tasks that know their version" above: each subtask a versioned task.

## Sync CDs to the home server (sync.sh)

sync.sh uploads only DVDs now. Add `~/CDs`, with the same rules: one disc at a
time, the ripping box that holds a disc owns it (its copy replaces the server's copy), and a disc removed from the
ripping box after its upload stays on the server.

- What is on the server now: `CDs/` has 205 discs. Its top level also has folders that look like the inside of one disc
  folder (`bin`, `flac-cd`, `flac-tracks`, `info`, `log`, an import log) and two `work-*` folders: left by an upload of
  a disc folder to the wrong place. The report must name them.
- A CD is done when `flac-tracks/.done-tag` is there (beets has tagged it).
- Its links: `by-<idtype>/` (by-mbdid, by-fdbid, by-isrc ...), `by-artist-title/`, `jellyfin/` and `jellyfin-susan/`.
  The Jellyfin links point to folders (`flac-tracks/flac/ARTIST/ALBUM`), not to files.
- Labels can start with a dot (`MBDID:.Ysixg7f...`): globs must still find them.
- `beets/musiclibrary.db` belongs to the ripping box: do not upload it. Decide what to do with beets after
  `--remove-local-after-upload`: the ripping box's library then names files that are gone. Perhaps the server keeps its
  own beets library.
- Busy: abcde or cdparanoia copying the CD, or the import (once CD processing is queued, see "Queue CD processing after
  the copy").
- Put the CD functions (cd_copied, cd_links ...) in cd-copy.sh, as the DVD ones are in the dvd-*.sh files, and add CD
  cases to tests/test-sync.sh.

## Keep the user's own details of a DVD (like more.tags for CDs)

- A file in info/, e.g. `info/more.tags`, that rip.sh reads but never writes. The user puts details there that no
  database gives, e.g. the season, the first episode, the year or the name.
- The user can also add any other tag, with any name. rip.sh keeps each one, and later code can use it (e.g. for the
  Jellyfin .nfo files).
- These details override media.conf. Now `--choose search` makes a new media.conf, and this removes a season that the
  user set.
- `--choose season N` and the like could write to this file, as
  `--choose title` writes to choices.tsv.
- Use the same format for CDs and DVDs, if possible.

## Run the ripper in a container (Podman, and Docker where there is no Podman)

For other boxes: the media box, a dedicated ripper box, or another person's computer. Not the home server. It may run
headless. One image, for CDs and DVDs, that both Podman and Docker can build and run. Docker is only for the user's own
machines that do not have Podman. Drafts in review: `media-magic-dev` mounts the project from the host, and
`media-magic` is built on it and copies the project in.

- Rootless Podman with `--userns=keep-id`. Docker with `--user $(id -u):$(id -g) --group-add cdrom`.
- The drive: `--device /dev/sr0`. A USB drive that is unplugged and plugged in again needs a restart of the container,
  or `--device-cgroup-rule='b 11:* rmw'` with a bind of `/dev`.
- Mount `~/DVDs`, `~/CDs`, `~/.config/media-magic` and `~/.config/beets` at the same paths as on the host.
- `--init`, so the background transcoder and its `exec` of itself are reaped.
- Run `--status`, `--choose` and the like inside the container (`podman exec`), perhaps with a small host wrapper. The
  pid in `transcoder.pid` is a container pid. Never run rip.sh on the host and in a container at the same time.
- First version: bind `/run/udev:ro` and `/run/media/$USER:rslave`, and use the desktop's automount. No code change.
- Headless: rip.sh must not need a mount of the disc. Read the IFO files for the DVDID and the check of the copy with
  libdvdread or a UDF reader. Check for a disc with the `CDROM_DRIVE_STATUS` ioctl, not `udevadm`. This also removes
  gvfs from the path, which hung on the UDF folder of `THE_MATRIX_16X9LB_N_AMERICA`.
- For now the image copies the host's `~/bin/dvdbackup` and `libdvdcss.so.2`, built for the same Ubuntu. A possibility
  for later: a multi-stage build that builds the dvdbackup fork (branch `media-magic`) and libdvdcss from source, so
  the image holds everything and needs nothing from the host.
- Headless CDs: beets runs with `import.quiet: yes`, so it asks nothing: it takes a strong match, and by default skips
  an album with none (`quiet_fallback: skip`). rip.sh then still writes `.done-tag`, so a skipped album is never tagged.
  Use `quiet_fallback: asis` to keep abcde's tags as the guess, note each album that was not a strong match, and let a
  human review those later on a box with a terminal (`beet import --from-logfile`). See "Queue CD processing after the
  copy", whose note that `beet import --autotag` asks questions is not true with this config. The beets library
  (`musiclibrary.db`) is on the ripping box: decide where it lives when there are several.
- sync.sh stays on the host, or gets only its one ssh key, read-only.

## Variants of a movie: full screen, widescreen, theatrical, special, extended

A disc, or several discs, can hold more than one version of the same movie. rip.sh links only the first one it finds
("Not linked, another disc already has ..."), or links the other as an extra ("Movie 10").

- Give each variant its own name, and link each one as a separate movie in Jellyfin, for now by hand:
  `Star Wars: Episode IV – A New Hope, Special Edition (1977)` (`A_NEW_HOPE`, 124 min) beside the 1977 cut
  (`STAR_WARS`, 121 min), and `Monsters, Inc., Full Screen (2001)` (title 10 of `DVDID:18da9a921170e3fa`, 4:3).
- Add a variant to `--choose`, e.g. `--choose LABEL title N variant "Full Screen"`, and guess it where the disc says:
  the aspect ratio in lsdvd (4:3 or 16:9) beside a title of the same length, and words in the volume label (`FF`,
  `WS`, `4X3`, `16X9`, `LETTERBOX`, `EXT`).
- Later, perhaps put the variants in one folder as Jellyfin versions (`Movie (Year) - Variant.mkv`).

## Split a title that holds several things

A chapter can now be chosen as a title of its own (`--choose LABEL title 3.1 episode S01E14 "NAME"`), and is
transcoded from `split/LABEL-t03c01.mkv` if there is one. Still to do:

- Make the split files in rip.sh: `ffmpeg -f dvdvideo -preindex 1 -title 3 -chapter_start 1 -chapter_end 1 -i bin/ID
  -map 0 -c copy`. For Topper (`DVDID:75ae3ed034646ab8`) this was done by hand.
- Find other titles that hold several episodes: chapters that are each as long as an episode, or the same opening
  more than once. Where the chapters do not match the episodes, split at the times where a new opening starts.

## Discs not yet copied, missing episodes, and damage

Not finished: insert each again to copy it. `Mansfield_Park_Side_A`, `WEST_WING_S6_D1`, `WEST_WING_S6_D2`,
`WEST_WING_S6_D4` and `HARRY_POTTER_5_ORDER_PHOENIX`.

Not yet inserted at all, as far as the episode gaps and the disc sets show:

- The West Wing: season 1 discs 1, 3 and 5 (episodes 1–4, 9–12, 17–19); season 2 discs 3 and 5 (9–12, 17–19); season
  3 disc 6 (19–22); season 4 disc 5 (17–20); season 5 discs 1 and 2 (1–8); season 6 discs 1, 2, 4 and 6 (1–8, 12–15,
  20–22); season 7 disc 3 (8–11).
- The Right Stuff: the second part (the copy `DVDID:b53e18cb6bab0982` holds 101 of its 193 minutes).
- The Pink Panther: disc 2 of 2 (`THE_PINK_PANTHER_LETTERBOX-1of2` is disc 1).

Damaged:

- Middlemarch A (`DVDID:e10d62ccb0d620e1`): titles 3 and 4 (episodes 2 and 3) are 64.5% and 68.7% zeros, and are not
  transcoded. Find another copy of the disc. Inserting this one again reads every damaged block again, and may take
  days.
- Night at the Museum (`A_NIGHT_AT_THE_MUSEUM_D1_FF`, `DVDID:76c7cd7706820e1e`): title 1, the film, is 22.0% zeros,
  and is not transcoded. Clean the disc and insert it again, or try the widescreen disc.
- Middlemarch B title 4 (0.37%) and Pirates of the Caribbean: Dead Man's Chest title 1 (0.01%) are within the limits
  and transcoded.
