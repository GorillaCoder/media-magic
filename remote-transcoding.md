# Idea: transcode DVDs on other machines over SSH

Status: idea only, saved 2026-12-19. Not implemented; do not build it until asked.

## Today

`rip.sh` runs one transcode at a time on this machine. Waiting titles are in
`~/DVDs/queue/{MEDIUM,FULL,LOW}`, one `label<TAB>title<TAB>seconds` line each,
taken in that order. A line leaves its queue when its encode ends.
See `transcode_dvds`, `next_job`, `queue_edit` and `handbrake` in `rip.sh`.

## Design

This machine keeps the queues, the locking and the finished files. Other
machines only run HandBrake. Each needs SSH key login, `rsync` and HandBrakeCLI.

1. **Machine list:** a config setting, e.g. `TRANSCODE_HOSTS="local desktop nas"`.
2. **One worker per machine,** all running here, each doing one encode at a time.
   The single `.transcode.lock` becomes one lock per machine.
3. **Claiming jobs:** under the queue lock, a worker moves a line from its queue
   to `queue/running/<host>`, so two machines never take the same title.
   Priority stays MEDIUM, FULL, LOW.
4. **Encoding:** `rsync` the disc's `bin/` to the machine once, run HandBrakeCLI
   there over `ssh`, and `rsync` the result back as `.partial.mkv`. Check its
   length here with `ffprobe`, as now, then rename it.
5. **Cleanup:** delete the remote `bin/` copy when that disc has no jobs left.

## Failures to handle

- Machine unreachable, or `ssh`/`rsync` fails: put the line back in its queue and
  stop using that machine for a while, so it does not fail job after job.
- The encode itself fails: log it and drop the line, as now.
- This machine restarts: put lines left in `queue/running/*` back in their queues.
- The connection drops mid-encode: make sure the remote HandBrake stops too.

## Notes

- `encode_MEDIUM` may encode twice and compare sizes. Keep that logic here, so
  only the `handbrake` function needs to know about remote machines.
- Use the same HandBrake version everywhere (1.11 here); options and results can
  differ between versions.
- A full disc is about 8 GB: a minute or two over gigabit, much longer on Wi-Fi.

## Open questions

1. Which machines, with what OS and CPU?
2. Are they wired, and always on?
3. Should this machine keep encoding too, or only rip and hand out jobs?
