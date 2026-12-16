#!/bin/bash
# 사용: run.sh <실행ID> <MEMORY_LIMIT> <CPU_MAX_OCCUPY> <MULTI_THREAD_ENABLE> [최대초] [표본간격]
set -eu

# 오류 메시지를 표준 오류로 보내고 실행을 중단한다
die() { printf 'run.sh: %s\n' "$1" >&2; exit 1; }

id=${1:-}
case $id in
  ''|.|..|*/*) die "실행ID가 올바르지 않습니다: ${id:-<빈 값>}" ;;
esac
export MEMORY_LIMIT="$2" CPU_MAX_OCCUPY="$3" MULTI_THREAD_ENABLE="$4"; max=${5:-900}; every=${6:-3}
export AGENT_HOME="$HOME/agent_home" AGENT_PORT=15034
export AGENT_UPLOAD_DIR="$AGENT_HOME/upload_files" AGENT_KEY_PATH="$AGENT_HOME/api_keys"
runs="${B4_RUNS_DIR:-$HOME/runs}"
# 앱 폴더로 이동한 뒤에도 처음 만든 실행 폴더에 기록한다
if [[ $runs != /* ]]; then
  runs="$PWD/$runs"
fi
d="$runs/$id"
export AGENT_LOG_DIR="$d/logs"
mkdir -p "$runs"
# 같은 ID로 동시에 실행해도 폴더를 만든 쪽만 기록한다
mkdir "$d" || die "새 실행 폴더를 만들 수 없습니다. 기존 경로라면 다른 실행 ID를 쓰세요: $d"
mkdir "$AGENT_LOG_DIR"
printf "run=%s MEMORY_LIMIT=%s CPU_MAX_OCCUPY=%s MULTI_THREAD_ENABLE=%s max=%ss sample=%ss\n" "$id" "$2" "$3" "$4" "$max" "$every" > "$d/conditions.txt"
cd "$AGENT_HOME" || die "작업 폴더로 이동할 수 없습니다: $AGENT_HOME"
start=$(date +%s.%N); date "+%Y-%m-%d %H:%M:%S.%3N %Z" > "$d/start.txt"
# script로 가상 터미널을 붙여 화면 출력이 버퍼에 묶이지 않게 한다
timeout -s TERM "$max" script -qfec '"$AGENT_HOME/bin/agent-leak-app"' "$d/app.out" >/dev/null 2>&1 &
tpid=$!
sleep 0.3
pgrep -P "$tpid" -x script > "$d/timeout.pid" || :
"$AGENT_HOME/bin/collect.sh" "$d" "$every" &
collector=$!
# 장애 종료와 관찰 시간 만료도 실험 결과다
rc=0
wait "$tpid" || rc=$?
end=$(date +%s.%N); date "+%Y-%m-%d %H:%M:%S.%3N %Z" > "$d/end.txt"
python3 -c "import sys;print(f\"exit={sys.argv[1]} elapsed={float(sys.argv[3])-float(sys.argv[2]):.1f}\")" "$rc" "$start" "$end" > "$d/result.txt"
wait "$collector"
