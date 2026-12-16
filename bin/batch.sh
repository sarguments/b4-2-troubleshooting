#!/bin/bash
set -eu
mkdir -p "$HOME/runs"
B4_RUNS_DIR=$(mktemp -d "$HOME/runs/batch.XXXXXXXX")
export B4_RUNS_DIR
echo "$B4_RUNS_DIR"

dl_extra() { # 교착 실행 중 추가 증거: $1 실행ID
  local d="$B4_RUNS_DIR/$1" launcher w n
  sleep 40
  read -r launcher w < "$d/pids.txt"
  launcher=${launcher#launcher=}
  w=${w#worker=}
  [[ $launcher =~ ^[0-9]+$ && $w =~ ^[0-9]+$ ]] || return 1
  for n in 1 2; do
    { echo "## $(date "+%F %T") 캡처 $n"
      echo "\$ ps -ef | grep [a]gent-leak"; ps -ef | grep [a]gent-leak
      echo "\$ pstree -p -t $launcher"; pstree -p -t "$launcher"
      echo "\$ ps -L -p $w -o pid,lwp,stat,pcpu,time,wchan:20"; ps -L -p "$w" -o pid,lwp,stat,pcpu,time,wchan:20
      echo "\$ top -H -b -n 2 -d 5 -p $w"; top -H -b -n 2 -d 5 -p "$w"
      echo "\$ grep -E \"State|VmRSS|Threads|voluntary\" /proc/$w/status"; grep -E "State|VmRSS|Threads|voluntary" "/proc/$w/status"
      echo "\$ stat -c \"%y %s %n\" logs/agent_app.log"; stat -c "%y %s %n" "$d/logs/agent_app.log"
      echo "\$ tail -2 logs/agent_app.log"; tail -2 "$d/logs/agent_app.log"
    } >> "$d/deadlock-evidence.txt" 2>&1
    sleep 50
  done
}
"$HOME/run.sh" oom-before-256 256 40 false 120 2
"$HOME/run.sh" oom-before-128 128 40 false 120 2
"$HOME/run.sh" oom-after-512  512 40 false 300 3
"$HOME/run.sh" cpu-before-80  512 80 false 120 1
"$HOME/run.sh" cpu-after-40   512 40 false 300 3
dl_extra dl-before-true &
dl_pid=$!
if ! "$HOME/run.sh" dl-before-true 512 40 true 180 2; then
  kill "$dl_pid" 2>/dev/null || :
  wait "$dl_pid" 2>/dev/null || :
  exit 1
fi
wait "$dl_pid"
"$HOME/run.sh" dl-after-false 512 40 false 180 2
date "+%F %T" > "$B4_RUNS_DIR/BATCH_DONE"
