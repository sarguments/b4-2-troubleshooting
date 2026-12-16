#!/bin/bash
set -u
dl_extra() { # 교착 실행 중 추가 증거
  d=$HOME/runs/$1; sleep 40
  w=$(cut -d" " -f2 $d/pids.txt | cut -d= -f2)
  for n in 1 2; do
    { echo "## $(date "+%F %T") 캡처 $n"
      echo "\$ ps -ef | grep [a]gent-leak"; ps -ef | grep [a]gent-leak
      echo "\$ pstree -p -t $w"; pstree -p -t "$(cut -d" " -f1 $d/pids.txt | cut -d= -f2)"
      echo "\$ ps -L -p $w -o pid,lwp,stat,pcpu,time,wchan:20"; ps -L -p $w -o pid,lwp,stat,pcpu,time,wchan:20
      echo "\$ top -H -b -n 2 -d 5 -p $w"; top -H -b -n 2 -d 5 -p $w
      echo "\$ grep -E \"State|VmRSS|Threads|voluntary\" /proc/$w/status"; grep -E "State|VmRSS|Threads|voluntary" /proc/$w/status
      echo "\$ stat -c \"%y %s %n\" logs/agent_app.log"; stat -c "%y %s %n" $d/logs/agent_app.log
      echo "\$ tail -2 logs/agent_app.log"; tail -2 $d/logs/agent_app.log
    } >> $d/deadlock-evidence.txt 2>&1
    sleep 50
  done
}
~/run.sh oom-before-256 256 40 false 120 2
~/run.sh oom-before-128 128 40 false 120 2
~/run.sh oom-after-512  512 40 false 300 3
~/run.sh cpu-before-80  512 80 false 120 1
~/run.sh cpu-after-40   512 40 false 300 3
dl_extra dl-before-true & ~/run.sh dl-before-true 512 40 true 180 2; wait
~/run.sh dl-after-false 512 40 false 180 2
date "+%F %T" > ~/runs/BATCH_DONE
