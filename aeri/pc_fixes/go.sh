#!/bin/sh
# script to start up E-AERI (restart loop changed Dec 2026, see AERI-procedures/aeri/pc_fixes)

# set up python path
export AERI_RUN=/cygdrive/c/aeri_run
export PYTHONPATH=$AERI_RUN/dmv.egg:$AERI_RUN/aeri.egg:$AERI_RUN/setuptools.egg

RESTART_LOG=/cygdrive/c/aeri-restart.log
#AE=$(date +'/cygdrive/c/AE%y%m%d')
AEDIR=$(date +'AE%y%m%d')
CYGROOT=/cygdrive/c
OUTDIR=Data
YESTERDAY=$CYGROOT/yesterday.txt
AE=/cygdrive/c/$AEDIR

mkdir -p $AE

#
# Modification to move the old data to a sub folder
#
if [ -s $YESTERDAY ] ; then

    DIRNAME=`cat $YESTERDAY`

    if [ $DIRNAME != $AEDIR ]; then


        if [ -d $CYGROOT/$DIRNAME ]; then

            mv $CYGROOT/$DIRNAME $CYGROOT/$OUTDIR/$DIRNAME
#            mv $CYGROOT/FTP/$DIRNAME $CYGROOT/$OUTDIR/FTP/$DIRNAME

            echo $AEDIR > $YESTERDAY

        fi
    fi
fi


ingest() {
cd /cygdrive/c
python <<EOF
import Ingest
Ingest.go()
EOF
date >> $RESTART_LOG
}

# Changed Dec 2026: same as the original, except that only quick failures in a row count toward
# the "power outage" reboot (acqeaeri.exe -sr = instrument + PC reboot).
# The original counted every ingest exit since boot, so ~5 isolated acqeaeri timeouts in a day
# rebooted the instrument and the PC. Here an ingest that ran 10 min or more before
# exiting resets the count and is restarted after 30 s.
n=0
while [ $n -lt 5 ]; do
    t0=`date +%s`
    ingest
    ran=$(( `date +%s` - t0 ))
    if [ $ran -ge 600 ]; then
        n=0
        echo "Ingest ran $ran s, restarting in 30 seconds..."
        sleep 30
    else
        n=$(( n + 1 ))
        echo "Ingest ran only $ran s (quick failure $n of 5)"
        if [ $n -lt 5 ]; then
            echo Waiting 90 seconds before restart attempt...
            sleep 90
        fi
    fi
done
echo Rebooting system, assuming power outage... >> $RESTART_LOG


if [ -f $AE/strike3 ]; then
    date >> $RESTART_LOG
    echo "STRIKE 3! - waiting for daily restart" >> $RESTART_LOG
    echo "STRIKE 3! - waiting for daily restart"
    /usr/bin/banner 'down'
    read CURSING
    exit 9
elif [ -f $AE/strike2 ]; then
    touch $AE/strike3
    echo "STRIKE 2! waiting for 15 minutes for system to cool down" >> $RESTART_LOG
    echo "STRIKE 2! waiting for 15 minutes for system to cool down"
    sleep 900
elif [ -f $AE/strike1 ]; then
    touch $AE/strike2
    echo "STRIKE 1! waiting for 5 minutes before restart" >> $RESTART_LOG
    echo "STRIKE 1! waiting for 5 minutes before restart"
    sleep 300
else
    touch $AE/strike1
fi
sync
/cygdrive/c/E-AERI/acqeaeri.exe -sr

