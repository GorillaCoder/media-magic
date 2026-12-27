# To Do

## Give back to the external databases

Upload any info we have that they lack, to improve their coverage.

- TheDiscDb (<https://github.com/TheDiscDb/data>): discs it does not have, or has
  without a `GlobalDiscId` (the same id as our `DVDMD5`). For example
  *It Happened One Night*, `DVDMD5:7efe61a2cc8aa2121dc6697871898020`.
- Wikidata and TVmaze: missing titles, years, lengths and episodes.
- Automatic Ripping Machine's database, which is looked up by `DVDID`.

Check first what each one accepts, and under which licence.

## Make rip.sh resilient to losing an external database

rip.sh uses TheDiscDb, Wikidata and TVmaze, which may stop working in the future.
It now continues with whichever of them it can reach, or else with the name in the
volume label, and `--choose LABEL name` needs none of them. Still to do:

- Keep a local copy of TheDiscDb's DVD data, which its MIT licence allows.

## Notice when a copy is stuck

vobcopy retries an unreadable spot forever: it hung for over an hour on one spot of
*Holiday Inn*. Stop the copy if it makes no progress for some minutes, and say so.

## Clean up after failed rips

A rip that fails early leaves its `~/DVDs/work-NNN` folder behind on purpose, so
that the failure can be examined later.

- When rip.sh starts, offer to delete those older than 30 days. Always ask first.
- Save the reason for the failure in the folder's `log/`. For DVDs it is now only
  shown in the terminal.

## Retry when lsdvd can not read a disc

One failed read is enough to reject a disc, as happened to one labelled
`CANT_TAKE_IT_WITH_YOU` on 2026-12-20 ("Invalid IFO for title 2"). Try again, and
if that fails too, suggest cleaning the disc or trying another drive.

## Identify discs whose label has no spaces

Nothing is found for a label such as `MRDEEDSGOESTOTOWN`. Perhaps look for the
title in the disc menu, which is now read only for shows and for discs with
several movies.

## Explore: our own disc database (a separate project)

Consider creating a database that others can use over the web.

- Several APIs: JSON REST, and a simple GET by any id, disc name, etc.
- It must handle multiple pressings, and multiple ids, for the same content.

## Test the Jellyfin "/" library bug with 12.4

Adding a library with the folder `/` sent Jellyfin 10.11.8 into endless crashes.
Check if 12.4 does the same, then finish and post the bug report.

- Steps and a throwaway container: `~/Services/jellyfin-bugtest/README.md`
- Draft reports: `bug-report.md` and `bug-report-2.md` in
  `~/Services/jellyfin-linuxserver/`. The second is only worth posting if 12.4
  also loses the root mark (`IsRoot`).
- Afterwards, delete `~/Services/jellyfin-linuxserver/crash.log` (1.5 GB).

## Upgrade Jellyfin

It runs 10.11.8, set in `~/Services/jellyfin-linuxserver/compose.yaml`.

- First to 10.11.11, the last 10.11 version.
- Later to 12.x. There are reports of trouble after that upgrade, so read the
  release notes and open issues first.
- Before each, stop Jellyfin and back up all of
  `~/.config/jellyfin-linuxserver/config`.

## Add to the status report (`rip.sh --status`)

- How far along the current encode is, as a percentage. `rip.sh` now throws away
  the progress that HandBrake prints, so it would have to be kept somewhere.
- When the current title, and the whole queue, should finish, from the speed so
  far and the lengths of the titles waiting.
- CDs being ripped. It only shows DVDs now.

## Keep the Iron Man extra

Title 2 of Iron Man (2008), `DVDID:e58d0bbd538c3b3a`, is a 24 minute extra
(probably a featurette). rip.sh skipped it, as less than half as long as the
film. Find its name, then keep it:

    rip.sh --choose DVDID:e58d0bbd538c3b3a title 2 extra "NAME"

## Tasks that know their version (CDs and DVDs)

Each stage of a rip should be a task with its own marker, so that a retry redoes
only what failed, and a changed or new task is redone on every disc without
redoing the rest. Today the markers (`.done`, or a file that exists) say a stage
was done, but not by which version of the code.

- One marker per task holding its version, e.g. `info/.done-ids` containing `2`.
  A task runs when its marker is missing or older than the version in the code.
  Bump the version when the task changes.
- Dependencies between tasks, so redoing one redoes those that use its result:
  new ids mean looking the disc up again.
- Tasks that work from the copy in `bin/` must not need the disc. Several ids
  (DVDID, DVDMD5, volume number) can be read from `bin/`, so a new id type need
  not wait for the disc.
- Fix `info/.done`: once it exists `vars.sh` is never written again, so discs
  already ripped never get a new id type.
- Resume a failed copy file by file: keep the VOBs already complete, copy only
  the rest. Now vobcopy starts the whole copy again.
- Running tasks in parallel gains little: one drive, and one encode at a time on
  purpose. Perhaps the database lookups.

## Queue CD processing after the copy

Now `rip_cd` does everything in the foreground: after the disc is copied to
`flac-cd/` and ejected, it splits the tracks, tags them with beets and links
them for Jellyfin before it waits for the next disc. Only the copy needs the
disc, so the rest could go to a queue, as DVD transcoding does, and the next CD
could be loaded at once.

- Queue each CD after `flac-cd/.done`, and let a background worker do the rest,
  like the DVD transcoder (single worker, pid file, exec itself after each job).
- Perhaps break it into subtasks with their own queues and priority, as DVDs
  have MEDIUM, FULL and LOW: split tracks, tag, Jellyfin links, later other
  formats (e.g. a lossy copy for phones).
- `beet import --autotag` asks questions, so it runs in the foreground, as its
  own queue: the background worker adds each split CD to a beet import queue.
  The user runs a task, e.g. `rip.sh --process-beet-import-queue`, that imports
  the queued CDs one after another, in the terminal. The user can stop it
  whenever they wish; the rest stays queued. A CD leaves this queue only when
  its import is done, and then goes on to the Jellyfin queue (later perhaps
  others).
- Show the CD queue in `rip.sh --status` (already in the status report item).
- Tie in with "Tasks that know their version" above: each subtask a versioned
  task.

## Keep the user's own details of a DVD (like more.tags for CDs)

- A file in info/, e.g. `info/more.tags`, that rip.sh reads but never writes.
  The user puts details there that no database gives, e.g. the season, the
  first episode, the year or the name.
- The user can also add any other tag, with any name. rip.sh keeps each one,
  and later code can use it (e.g. for the Jellyfin .nfo files).
- These details override media.conf. Now `--choose search` makes a new
  media.conf, and this removes a season that the user set.
- `--choose season N` and the like could write to this file, as
  `--choose title` writes to choices.tsv.
- Use the same format for CDs and DVDs, if possible.
