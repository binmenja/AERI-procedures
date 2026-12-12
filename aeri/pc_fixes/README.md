# AERI PC fixes (spurious reboots)

Since we have them our AERIs were rebooting (instrument and PC) for no good reason. From C:\aeri-restart.log, the "power outage" reboots (`acqeaeri.exe -sr`) per day (these are average):

| Year | Gault | Burnside |
| --- | --- | --- |
| 2022 | 4.0 | 2.2 |
| 2023 | 2.7 | 1.4 |
| 2024 | 1.9 | 1.2 |
| 2025 | 1.4 | 1.4 |
| 2026 (before the fix) | 1.5 | 0.5 |

Each reboot also adds a "strike". At the third one in a day the ingest stops until the midnight restart: Gault had 176 of those in 2022 and 135 in 2023, which is roughly 3800 and 2500 hours without data (!!!). After the fix, Gault had one -sr reboot in its first two days (Dec 8, a real instrument hang) and none from timeouts.

The causes were in the scripts on the AERI PC, not in the instrument:

- acqeaeri.exe gives up on an acquisition a few times a day ("Timeout waiting for acquisition status"). The ingest exits and go.sh restarts it, which is fine. But go.sh counted every exit since the PC started, and at the 5th one it ran `acqeaeri.exe -sr`, which reboots the instrument and the PC.
- After a reboot, the watchdog (mr_tcp_monitor.bat) pinged the instrument after only 30 s, found it still starting and rebooted it again.
- The archive job (WSL cron, process_aeri.sh) ran every minute of even hours, using 6 pigz threads at full priority. Around midnight Cygwin could not fork, which caused more restarts.
- ingest_monitor.py sometimes killed a healthy ingest, because it read the clock before reading the ~100 MB ingest.log.

The timeouts themselves still happen. Each one now costs about 3.5 min of data instead of a reboot. We don't know their cause yet. After `ACQSTART`, the FTSW (ABB's Java software) never reports the acquisition as finished, and acqeaeri.out shows "Timeout waiting for acquisition status". Housekeeping data keeps arriving at the same time, so the PC-instrument link stays up. It happens on all three AERIs at a steady rate around the clock (about 1.5 per 1000 acquisitions at Gault, 0.6 at Burnside, 0.85 at mobile). It is not caused by the watchdog, the archive job or Java pauses in the FTSW. The FTSW does not log its own reason, so finding it needs ABB, but it seems no one there work on the issue.

For the reason above, I have made this little bash script that is supposed to improve the data collection of our AERIs.

## What the script changes

| File | Change |
| --- | --- |
| `C:\aeri_run\go.sh` | Replaced with `go.sh` from this folder. Only 5 quick failures in a row (each under 10 min) lead to the `-sr` reboot. |
| `C:\aeri_run\ingest_monitor.py` | One line added before `cT = ...`: `currentTime = time.strftime("%H:%M:%S")` |
| `C:\E-AERI\mr_tcp_monitor.bat` | First wait after logon 30 s -> 300 s (as in ABB's version; I think this was a typo I made in the past). `%date %time%` -> `%date% %time%` so rebootLog.txt has dates. |
| WSL crontab | `* */2 * * *` -> `45 */2 * * *`, output to `cron_out.txt` |
| `process_aeri.sh` | `nice -n 19` on cp, tar and pigz, and `pigz -6 -p 2` instead of `-9 -p 6` |

Each fix is checked first. If it is already there, or the file does not look like the one we know, the script leaves it alone and says so.

Already done: Gault (2026-12-05 to 12-07, by hand) and Burnside (2026-12-08, by hand). Not done yet: mobile.

## How to run it

1. Copy this folder to the AERI PC, for example to `C:\aeri_run\pc_fixes`. Use scp or a USB stick. Do not put it in `C:\E-AERI`, because the ingest moves any new file found there.
   ```
   scp -r pc_fixes aeri-gault:/cygdrive/c/aeri_run/
   ```
   The files must keep Unix line endings, so don't open and save them in Notepad.
2. Open Cygwin on the PC (or ssh in) and run:
   ```
   cd /cygdrive/c/aeri_run/pc_fixes
   bash apply_fixes.sh
   ```
   It first lists each fix as "already done", "would be changed" or "skipped", then asks y/n. With n (or with `--check`), nothing is changed.

   With y, it also asks you to close the minimized watchdog window before changing mr_tcp_monitor.bat, then starts the watchdog again through Task Scheduler. If go.sh is not the usual SSEC version, the list shows the differences and it asks again before replacing it.

Notes:
- Not between 23:30 and 00:30 (daily reboot and archive). The script refuses as it is risky for the data.
- It waits by itself if ingest_monitor.py is about to run (minute x5).
- go.sh is used from the next PC start. The others take effect right away or at their next run.

## Going back

Before a file is changed, the original is also kept next to it as `_og` (`go_og.sh`, `ingest_monitor_og.py`, `process_aeri_og.sh`, `crontab_og.txt` in the same folder as process_aeri.sh). The watchdog's copy goes to `C:\aeri_backups\mr_tcp_monitor_og.bat` instead of `C:\E-AERI`. An existing `_og` file is never overwritten, so it always stays the first original.

Everything that was changed is also copied to `C:\aeri_backups\fixes_<date>_<time>\`, together with a log and `undo.sh`:
```
bash /cygdrive/c/aeri_backups/fixes_<date>_<time>/undo.sh
```
Close the watchdog window before running it, then start the watchdog again from Task Scheduler, or reboot.

## Checking it worked

The day after the next reboot, look at:
- `C:\aeri-restart.log`: isolated "Ingest ran ... restarting in 30 seconds" lines are fine. "Rebooting system, assuming power outage" should only come after a real outage.
- `C:\E-AERI\rebootLog.txt`: should now have dates.
- `C:\AEyymmdd\cal\acqeaeri.out`: the timeouts are still there. That is expected.
