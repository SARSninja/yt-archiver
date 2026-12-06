# yt-archiver

Turns a YouTube Takeout subscriptions export into a download list for [yt-dlp](https://github.com/yt-dlp/yt-dlp), so you can archive new videos from the channels you follow.

## What it does

`getlatestyoutube.pl` reads `subscription_manager.opml` (your YouTube subscriptions export), fetches each channel's RSS feed, keeps the videos published inside the chosen time window, and writes:

- `ytdl.txt` — one video URL per line, for yt-dlp
- `ytdl.html` — the same videos as a browsable page
- `rawdog.txt` — feed list, only with `--rawdog`

## Requirements

- Perl 5.10 or newer
- CPAN modules `XML::Twig` and `libwww-perl` (LWP). On Debian/Ubuntu: `sudo apt install libxml-twig-perl libwww-perl`
- `yt-dlp` on your `PATH`
- For the download script: a POSIX shell with GNU `split` (Linux or WSL)

## Setup

1. Export your subscriptions from [YouTube Takeout](https://takeout.google.com/).
2. Put the exported `subscription_manager.opml` in this folder, and run the script from the same folder.

## Use

Generate the list for the last day:

    perl getlatestyoutube.pl

Other time windows:

    perl getlatestyoutube.pl --days=7
    perl getlatestyoutube.pl --hours=12

The script prints a single yt-dlp command you can copy, or use the included script to download 8 jobs in parallel:

    sh 8mdl.sh

## Options

| Option | Meaning |
| --- | --- |
| `--days=N` | Include videos from the last N days (default 1) |
| `--hours=N` | Include videos from the last N hours |
| `--tstamp` | Include only videos newer than the current `ytdl.html` (the file must exist) |
| `--debug` | Ignore the time window and include every video in the feeds |
| `--curl` | Fetch feeds with the `curl` binary instead of Perl's LWP |
| `--rawdog` | Also write `rawdog.txt` |

`--days` and `--hours` cannot be used together.

## Notes

- Each run deletes matching `dlist*` and `log*.txt` files in the current folder.
- Downloads skip formats larger than 200 MB (`-f "[filesize<200M]"`).
- Bad or incomplete feed entries are skipped (with HTTP retries) instead of aborting the run.
