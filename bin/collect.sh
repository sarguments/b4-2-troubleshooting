#!/bin/bash
# 사용: collect.sh <실행 폴더> [간격초]
# 앱이 살아 있는 동안 monitor.sh 한 줄과 ps·top·스레드 표본을 같은 시각에 남긴다.
set -u
dir=$1; every=${2:-3}
here=$(cd "$(dirname "$0")" && pwd)
export AGENT_LOG_DIR=$dir/logs

# 런처(timeout의 자식)와 워커(런처의 자식)를 구분해 기록한다
for _ in $(seq 50); do
    launcher=$(pgrep -P "$(cat "$dir/timeout.pid" 2>/dev/null)" -x agent-leak-app) && break
    sleep 0.2
done
for _ in $(seq 50); do
    worker=$(pgrep -P "${launcher:-0}" -x agent-leak-app) && break
    sleep 0.2
done
printf 'launcher=%s worker=%s\n' "${launcher:-?}" "${worker:-?}" > "$dir/pids.txt"
[[ -n ${worker:-} ]] || exit 1

while kill -0 "$worker" 2>/dev/null; do
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    "$here/monitor.sh" >/dev/null 2>>"$dir/monitor.err"
    { echo "## $ts"; ps -p "$launcher,$worker" -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm; } >> "$dir/ps.log" 2>&1
    { echo "## $ts"; top -b -n 1 -p "$worker" | head -8; } >> "$dir/top.log" 2>&1
    { echo "## $ts"; ps -L -p "$worker" -o pid,lwp,stat,pcpu,wchan:20,comm; } >> "$dir/threads.log" 2>&1
    sleep "$every"
done
echo "## $(date '+%Y-%m-%d %H:%M:%S') worker $worker gone" >> "$dir/ps.log"
