#!/bin/bash
# 사용: run.sh <실행ID> <MEMORY_LIMIT> <CPU_MAX_OCCUPY> <MULTI_THREAD_ENABLE> [최대초] [표본간격]
set -u
id=$1; export MEMORY_LIMIT=$2 CPU_MAX_OCCUPY=$3 MULTI_THREAD_ENABLE=$4; max=${5:-900}; every=${6:-3}
export AGENT_HOME=$HOME/agent_home AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files AGENT_KEY_PATH=$AGENT_HOME/api_keys
d=$HOME/runs/$id; export AGENT_LOG_DIR=$d/logs
rm -rf "$d"; mkdir -p "$AGENT_LOG_DIR"
printf "run=%s MEMORY_LIMIT=%s CPU_MAX_OCCUPY=%s MULTI_THREAD_ENABLE=%s max=%ss sample=%ss\n" "$id" "$2" "$3" "$4" "$max" "$every" > "$d/conditions.txt"
cd "$AGENT_HOME"
start=$(date +%s.%N); date "+%Y-%m-%d %H:%M:%S.%3N %Z" > "$d/start.txt"
# script로 가상 터미널을 붙여 화면 출력이 버퍼에 묶이지 않게 한다
timeout -s TERM "$max" script -qfec "$AGENT_HOME/bin/agent-leak-app" "$d/app.out" >/dev/null 2>&1 &
tpid=$!
sleep 0.3; pgrep -P $tpid -x script > "$d/timeout.pid.tmp"; s=$(cat "$d/timeout.pid.tmp"); echo "$s" > "$d/timeout.pid"
"$AGENT_HOME/bin/collect.sh" "$d" "$every" &
wait $tpid; rc=$?
end=$(date +%s.%N); date "+%Y-%m-%d %H:%M:%S.%3N %Z" > "$d/end.txt"
wait
python3 -c "import sys;print(f\"exit={sys.argv[1]} elapsed={float(sys.argv[3])-float(sys.argv[2]):.1f}\")" "$rc" "$start" "$end" > "$d/result.txt"
