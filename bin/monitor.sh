#!/bin/bash
# B4-2 관제: 한 번 호출하면 표본 한 줄을 남기고 끝난다. 반복은 호출하는 쪽(collect.sh 등)이 맡는다.
# B4-1 monitor.sh의 시스템 CPU·MEM·DISK 측정 방식을 그대로 쓰고, 대상 워커의 CPU·RSS·스레드 수를 더했다.
set -u
set -o pipefail
export LC_ALL=C

port=${AGENT_PORT:-15034}
process=${MONITOR_PROCESS:-agent-leak-app}
log_dir=${AGENT_LOG_DIR:-.}
interval=${MONITOR_SAMPLE_SECONDS:-1}

fail() { printf '[ERROR] %s\n' "$1" >&2; exit 1; }

# 대상 선택: 15034를 실제로 LISTEN 중인 PID가 워커다.
# 제공 앱은 런처(부모)와 워커(자식) 두 프로세스로 뜨므로 이름(pgrep)만으로 고르면 런처를 잡을 수 있다.
pid=$(ss -H -ltnp "sport = :$port" 2>/dev/null | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)
if [[ -z $pid ]]; then
    # 포트를 놓은 뒤(교착 등)에도 추적할 수 있게 이름 기준으로 가장 마지막 자식을 고른다
    pid=$(pgrep -n -x "$process") || fail "Cannot find process: $process"
fi
[[ -r /proc/$pid/stat ]] || fail "Process vanished: $pid"

# /proc/stat 전체 CPU 행과 /proc/<pid>/stat의 utime+stime을 같은 구간에서 두 번 읽는다
read_cpu() { awk '$1=="cpu"{t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6; exit}' /proc/stat; }
read_proc() { awk '{sub(/^.*\) /,""); print $12+$13}' "/proc/$pid/stat"; }
read -r t1 i1 < <(read_cpu) || fail 'Cannot read /proc/stat'
p1=$(read_proc) || fail "Cannot read /proc/$pid/stat"
sleep "$interval"
read -r t2 i2 < <(read_cpu) || fail 'Cannot read /proc/stat'
p2=$(read_proc) || fail "Process exited during sample: $pid"
hz=$(getconf CLK_TCK)

# 시스템 CPU: 전체 코어 합 기준 사용률. 프로세스 CPU: 한 코어=100% 기준(top과 같은 표기)
cpu=$(awk -v a="$t1" -v b="$t2" -v c="$i1" -v d="$i2" 'BEGIN{e=b-a; printf "%.1f", (e>0)?100*(e-(d-c))/e:0}')
pcpu=$(awk -v a="$p1" -v b="$p2" -v hz="$hz" -v s="$interval" 'BEGIN{printf "%.1f", 100*(b-a)/hz/s}')
mem=$(awk '$1=="MemTotal:"{t=$2} $1=="MemAvailable:"{a=$2} END{printf "%.1f", 100*(t-a)/t}' /proc/meminfo)
rss=$(awk '$1=="VmRSS:"{printf "%d", $2/1024}' "/proc/$pid/status")
threads=$(awk '$1=="Threads:"{print $2}' "/proc/$pid/status")
state=$(awk '$1=="State:"{print $2}' "/proc/$pid/status")
disk=$(df -P / | awk 'NR==2{print $(NF-1)+0}')

sample=$(printf '[%s] PID:%s STATE:%s PROC_CPU:%s%% RSS:%sMB THREADS:%s SYS_CPU:%s%% SYS_MEM:%s%% DISK_USED:%s%%' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "$pid" "$state" "$pcpu" "$rss" "$threads" "$cpu" "$mem" "$disk")
printf '%s\n' "$sample" >> "$log_dir/monitor.log" || fail "Cannot append to $log_dir/monitor.log"
printf '%s\n' "$sample"
