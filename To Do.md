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
- Which encode it is on. If a MEDIUM copy comes out too big, it is encoded again
  more slowly (the .partial.small.mkv), and the percentage starts over.
- When the current title, and the whole queue, should finish, from the speed so
  far and the lengths of the titles waiting.
- CDs being ripped. It only shows DVDs now.

