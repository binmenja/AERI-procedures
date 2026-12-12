#!/bin/bash
# Fixes for the spurious instrument/PC reboots on the AERI PCs (done on Gault and Burnside, Dec 2026).
# Run it in Cygwin on the AERI PC, from this folder:
#   bash apply_fixes.sh --check    only lists what is already done and what would change
#   bash apply_fixes.sh            lists the same, then asks before changing anything
# Originals are copied to C:\aeri_backups\fixes_<date>_<time>, with undo.sh to put them back.
# See README.md.

RUN=/cygdrive/c/aeri_run
EAERI=/cygdrive/c/E-AERI
HERE=$(cd "$(dirname "$0")" && pwd)
OG_GO=e83496a75e0ac60a63ebb194262066c8   # go.sh as installed by SSEC on Gault/Burnside/mobile

STAMP=$(date +%Y%m%d_%H%M%S)
BK=/cygdrive/c/aeri_backups/fixes_$STAMP
BKW=/mnt/c/aeri_backups/fixes_$STAMP     # same folder seen from WSL

WSL=
for w in /cygdrive/c/Windows/Sysnative/wsl.exe /cygdrive/c/Windows/System32/wsl.exe; do
    [ -x $w ] && WSL=$w && break
done

say() {
    echo "  $*"
    [ $CHECK = 0 ] && echo "$*" >> $BK/log.txt
}

# something that would change (first pass only)
todo() {
    say "$*"
    TODO=$((TODO + 1))
}

# copy the original to the backup folder and add the line that restores it to undo.sh.
# Also keep it next to the file as <name>_og.<ext> (go_og.sh etc.), unless one is already there.
# For C:\E-AERI the _og copy goes to C:\aeri_backups, because the ingest moves new files from there.
backup() {
    cp -p "$1" $BK/
    n=$(basename "$1")
    echo "cp -p $BK/$n $BK/$n.tmp && mv $BK/$n.tmp $1" >> $BK/undo.sh
    d=$(dirname "$1")
    [ "$d" = "$EAERI" ] && d=/cygdrive/c/aeri_backups
    [ -e "$d/${n%.*}_og.${n##*.}" ] || cp -p "$1" "$d/${n%.*}_og.${n##*.}"
}

# Each fix is checked first. With CHECK=1 it only says what it would do, with CHECK=0 it does it.
fixes() {

# 1. go.sh: only 5 quick ingest failures in a row lead to the -sr reboot
f=$RUN/go.sh
if grep -q "quick failure" $f; then
    say "go.sh: already done"
elif ! grep -q "assuming power outage" $f; then
    say "go.sh: not the expected file, skipped"
else
    ok=y
    if [ "$(md5sum < $f | cut -c1-32)" != $OG_GO ]; then
        if [ $CHECK = 1 ]; then
            echo "  go.sh is not the usual original. Differences with the new one:"
            diff $f $HERE/go.sh
        else
            read -p "  go.sh is not the usual original (differences above). Replace it anyway? (y/n) " ok
        fi
    fi
    if [ $CHECK = 1 ]; then
        todo "go.sh: would be replaced (only 5 quick ingest failures in a row lead to the -sr reboot)"
    elif [ "$ok" = y ]; then
        backup $f
        cp $HERE/go.sh $RUN/go.new && chmod 755 $RUN/go.new && mv $RUN/go.new $f
        say "go.sh: replaced, active from the next PC start"
    else
        say "go.sh: left as it is"
    fi
fi


# 2. ingest_monitor.py: take the current time after reading ingest.log, not before
f=$RUN/ingest_monitor.py
if [ ! -f $f ] || ! grep -q '^cT = timedelta' $f; then
    say "ingest_monitor.py: not the expected file, skipped"
elif grep -B1 '^cT = timedelta' $f | grep -q '^currentTime = time.strftime'; then
    say "ingest_monitor.py: already done"
elif [ $CHECK = 1 ]; then
    todo "ingest_monitor.py: one line would be added (reads the clock after ingest.log, stops it killing healthy ingests)"
else
    # the monitor runs at minute x5, stay away from it
    while m=$((10#$(date +%M) % 10)); [ $m -ge 4 ] && [ $m -le 7 ]; do
        echo "waiting for ingest_monitor.py to run (minute x5)..."
        sleep 30
    done
    backup $f
    cr=
    grep -q $'\r' $f && cr=$'\r'
    awk -v cr="$cr" '/^cT = timedelta/ { print "currentTime = time.strftime(\"%H:%M:%S\")" cr } { print }' $f > $RUN/ingest_monitor.tmp \
        && mv $RUN/ingest_monitor.tmp $f
    say "ingest_monitor.py: line added, active at its next run"
fi


# 3. mr_tcp_monitor.bat: wait 300 s after logon before the first ping, and dates in rebootLog.txt
f=$EAERI/mr_tcp_monitor.bat
if [ ! -f $f ]; then
    say "mr_tcp_monitor.bat: not found, skipped"
elif ! grep -q '%date %time%' $f && ! sed -n '1,/^:loop/p' $f | grep -q '^timeout 30 *> *NUL'; then
    say "mr_tcp_monitor.bat: already done"
elif [ $CHECK = 1 ]; then
    todo "mr_tcp_monitor.bat: would be changed (first ping after 300 s instead of 30 s, dates in rebootLog.txt)"
else
    # new file is made outside C:\E-AERI, the ingest moves new files from there
    sed -b -e '1,/^:loop/s/^timeout 30 *> *NUL/timeout 300 >NUL/' -e 's/%date %time%/%date% %time%/' $f > $BK/mr.tmp
    diff $f $BK/mr.tmp
    task=$(schtasks.exe /query /fo csv /v 2>/dev/null | tr -d '\r' | grep -i mr_tcp_monitor | head -1 | cut -d, -f2 | tr -d '"' | sed 's/^\\//')
    echo "  The watchdog reads its file while it runs, so it has to be stopped first."
    echo "  Close the minimized mr_tcp_monitor window in the taskbar."
    read -p "  Done? (y to go on, n to skip) " ok
    if [ "$ok" = y ]; then
        echo "echo 'watchdog: close its window first, then start it again (task \"$task\") or reboot'" >> $BK/undo.sh
        backup $f
        mv $BK/mr.tmp $f
        if [ -n "$task" ] && schtasks.exe /run /tn "$task" > /dev/null; then
            say "mr_tcp_monitor.bat: changed, watchdog started again (task \"$task\")"
        else
            say "mr_tcp_monitor.bat: changed, watchdog NOT started again, start it by hand or reboot"
        fi
    else
        rm -f $BK/mr.tmp
        say "mr_tcp_monitor.bat: left as it is"
    fi
fi


# 4. WSL crontab: archive job once at minute 45 of even hours instead of every minute
# 5. process_aeri.sh: archive job runs at low priority and with fewer pigz threads
if [ -z "$WSL" ]; then
    say "crontab, process_aeri.sh: no WSL on this PC, skipped"
else
    cur=$($WSL -e crontab -l 2>/dev/null | tr -d '\r')
    p=$(echo "$cur" | grep -v '^#' | grep -o '/[^ ]*process_aeri\.sh' | head -1)
    if [ -z "$p" ]; then
        say "crontab: no process_aeri.sh line, skipped"
    elif echo "$cur" | grep -q '^45 \*/2 .*process_aeri\.sh'; then
        say "crontab: already done"
    elif [ $CHECK = 1 ]; then
        todo "crontab: would be changed (archive job once at minute 45 of even hours)"
    else
        echo "$cur" > $BK/crontab.txt
        og=$(dirname "$p" | sed 's#^/mnt/c/#/cygdrive/c/#')/crontab_og.txt
        [ -e $og ] || echo "$cur" > $og
        { echo "$cur" | grep -v -e '^DATE=' -e '^FILE_NAME=' -e 'process_aeri\.sh'
          echo "45 */2 * * * $p >> $(dirname $p)/cron_out.txt 2>&1"; } > $BK/crontab_new.txt
        if $WSL -e crontab $BKW/crontab_new.txt; then
            echo "$WSL -e crontab $BKW/crontab.txt" >> $BK/undo.sh
            say "crontab: changed"
        else
            say "crontab: FAILED, nothing changed"
        fi
    fi

    f=$(echo "${p:-/mnt/c/calin/process_aeri.sh}" | sed 's#^/mnt/c/#/cygdrive/c/#')
    if [ ! -f $f ]; then
        say "process_aeri.sh: not found, skipped"
    elif grep -q 'nice -n 19 tar' $f; then
        say "process_aeri.sh: already done"
    elif ! grep -q 'cp -rf \$i \$i\.bak' $f || ! grep -q 'tar cvf - "\$i" | pigz' $f; then
        say "process_aeri.sh: not the expected file, skipped"
    elif [ $CHECK = 1 ]; then
        todo "process_aeri.sh: would be changed (archive at low priority, pigz -6 -p 2)"
    elif $WSL -e pgrep -f '[p]rocess_aeri' > /dev/null; then
        say "process_aeri.sh: the archive job is running right now, skipped, run this again later"
    else
        backup $f
        sed -e 's/cp -rf \$i \$i\.bak/nice -n 19 &/' \
            -e 's/tar cvf - "\$i" | pigz -[0-9] -p [0-9]*/nice -n 19 tar cvf - "$i" | nice -n 19 pigz -6 -p 2/' $f > $f.tmp
        if bash -n $f.tmp; then
            mv $f.tmp $f
            say "process_aeri.sh: changed"
        else
            rm -f $f.tmp
            say "process_aeri.sh: FAILED (syntax), nothing changed"
        fi
    fi
fi

}


echo "Checking $(hostname):"
CHECK=1
TODO=0
fixes
echo
if [ $TODO = 0 ]; then
    echo "Nothing to change."
    exit 0
fi
[ "$1" = "--check" ] && exit 0

read -p "Apply the $TODO change(s) listed above? (y/n) " ok
if [ "$ok" != y ]; then
    echo "Nothing changed."
    exit 0
fi

hm=$((10#$(date +%H%M)))
if [ $hm -ge 2330 ] || [ $hm -lt 30 ]; then
    echo "Not between 23:30 and 00:30 (daily reboot and archive). Nothing changed, try later."
    exit 1
fi
mkdir -p $BK || exit 1
echo "# undo the changes of apply_fixes.sh $STAMP (run in Cygwin: bash $BK/undo.sh)" > $BK/undo.sh
echo
echo "Applying:"
CHECK=0
echo "apply_fixes.sh $STAMP on $(hostname)" > $BK/log.txt
fixes
echo
echo "Originals, log and undo.sh are in C:\\aeri_backups\\fixes_$STAMP"
