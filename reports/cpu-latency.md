[Bug] CPU Latency - CpuWorker 부하가 50%를 넘는 순간 Watchdog이 SIGTERM으로 워커를 종료함 (CPU_MAX_OCCUPY=80)

## 1. Description (현상 설명)

- **무엇이 일어났나:** `CPU_MAX_OCCUPY=80`으로 실행하면 CpuWorker가 보고하는 부하(`Current Load`)가 5%에서 계속 오른다. 약 34초 뒤 50.55%에서 `CPU Threshold Violated!`와 `WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM)`이 찍히고 프로세스가 종료된다.
- **언제·어디서:** 2026-12-16 14:45:05~14:45:42 KST. Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`. 앱은 `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`)이다.
- **재현 경로:** 부팅 검사 통과 → `[ CPU ] Limit: 80% [ WARNING: Recommend Under 50% ]` → `[CpuWorker] Started. Maximum CPU Limit: 80%` → 약 3초마다 부하 상승 → 50%를 넘은 직후 Watchdog 종료.
- **고정 조건:** `MEMORY_LIMIT=512`, `MULTI_THREAD_ENABLE=false`, 같은 바이너리·같은 머신. 바꾼 변수는 `CPU_MAX_OCCUPY` 하나다.
- **영향:** 15034 포트를 쥔 워커가 종료되어 서비스가 중단된다. 같은 조건에서 3회 재현했다(80% 2회, 100% 1회).

## 2. Evidence & Logs (증거 자료)

### 2-1. 앱이 보고한 CPU 부하 급상승 구간

```text
[ evidence/cpu-before-80/app.log.txt 31~46행 발췌 ]
2026-12-16 14:45:08,037 [INFO] [CpuWorker] Started. Maximum CPU Limit: 80%
2026-12-16 14:45:08,037 [INFO] [CpuWorker] Current Load: 5.00%
2026-12-16 14:45:17,388 [INFO] [CpuWorker] Current Load: 12.45%
2026-12-16 14:45:26,744 [INFO] [CpuWorker] Current Load: 30.13%
2026-12-16 14:45:36,097 [INFO] [CpuWorker] Current Load: 45.59%
2026-12-16 14:45:39,216 [INFO] [CpuWorker] Current Load: 49.33%
2026-12-16 14:45:42,333 [INFO] [CpuWorker] Current Load: 50.55%
2026-12-16 14:45:42,434 [CRITICAL] [CpuWorker] CPU Threshold Violated! (50.550000000000004%).
>>> [SYSTEM] WATCHDOG: INITIATING EMERGENCY ABORT (SIGTERM) <<<
Script done on 2026-12-16 14:45:42+09:00 [COMMAND_EXIT_CODE="143"]
```

- 34초 동안 부하가 5.00% → 50.55%로 10배 올랐다. 특히 14:45:17~14:45:36의 19초 동안 12% → 46%로 가장 가파르게 올랐다.
- 종료 코드 143 = 128 + 15(SIGTERM). 로그의 `EMERGENCY ABORT (SIGTERM)`과 일치한다. 즉 오류로 인한 충돌(예: 세그폴트 139, 예외 종료 1)이 아니라 **의도된 정상 종료 신호**다.

### 2-2. 같은 시간대 monitor.sh 관제와 top·ps 출력

```text
[ evidence/cpu-before-80/logs/monitor.log 발췌 ]  1초 구간 측정, 약 2초 간격
[2026-12-16 14:45:07] PID:6432 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.2% SYS_MEM:3.8% DISK_USED:1%
[2026-12-16 14:45:20] PID:6432 STATE:S PROC_CPU:2.0% RSS:18MB THREADS:1 SYS_CPU:0.7% SYS_MEM:3.9% DISK_USED:1%
[2026-12-16 14:45:27] PID:6432 STATE:S PROC_CPU:3.0% RSS:18MB THREADS:1 SYS_CPU:0.8% SYS_MEM:3.9% DISK_USED:1%
[2026-12-16 14:45:36] PID:6432 STATE:S PROC_CPU:5.0% RSS:18MB THREADS:1 SYS_CPU:0.8% SYS_MEM:3.9% DISK_USED:1%
[2026-12-16 14:45:40] PID:6432 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.3% SYS_MEM:4.0% DISK_USED:1%

[ evidence/cpu-before-80/top.log 14:45:39 표본 ]  top -b -n 1 -p 6432
%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni,100.0 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
   6432 agent     30  10   28316  18700  10208 S   0.0   0.1   0:00.32 agent-l+

[ evidence/cpu-before-80/ps.log ]  ps -p 6431,6432 -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm
   6431    6430 Ss+        00:34  0.1  0.0  2196    1   0 agent-leak-app   ← 런처
   6432    6431 SN+        00:34  0.9  0.1 18700    1  10 agent-leak-app   ← 워커(15034 LISTEN)
## 2026-12-16 14:45:44 worker 6432 gone
```

- **대상 PID 식별:** `monitor.sh`는 `ss -ltnp`로 15034를 LISTEN하는 PID를 고른다. 그래서 런처 6431이 아닌 워커 6432를 추적했다. 시스템 전체 CPU(`SYS_CPU`, 2코어 합산 기준)와 대상 워커 CPU(`PROC_CPU`, 1코어=100% 기준)를 따로 기록했다.
- **앱 수치와 OS 수치가 다르다:** 앱이 50%를 보고한 구간에도 OS가 잰 워커 CPU는 최대 5.0%, 시스템 전체는 최대 0.8%였다. 워커가 34초 동안 쓴 누적 CPU 시간은 0.32초(`TIME+`)뿐이다. 이 바이너리의 `Current Load`는 실제 CPU 점유가 아니라 **앱 내부에서 계산한 부하 지표**로 보인다. 그래서 OS 도구로는 급등이 관측되지 않는다. 보고서는 두 값을 섞지 않고 따로 적는다.

### 2-3. 임계치 비교 (탐색 실행 포함)

| 실행 ID | CPU_MAX_OCCUPY | 종료 직전 부하 | 생존 시간 | 종료 |
| --- | --- | --- | --- | --- |
| `explore/probe2` | 80% | 52.24% | 45.9초 | WATCHDOG SIGTERM, 143 |
| `explore/probe3` | 100% | 59.00% | 27.2초 | WATCHDOG SIGTERM, 143 |
| `cpu-before-80` | 80% | 50.55% | 36.5초 | WATCHDOG SIGTERM, 143 |

- 설정값이 80이든 100이든 **부하가 50%를 처음 넘는 표본**에서 종료됐다. 부팅 화면의 `Recommend Under 50%`와도 맞는다.

## 3. Root Cause Analysis (원인 분석)

- **관측 사실:** CpuWorker의 부하가 계단식으로 오르다가 50%를 넘은 직후 0.1초 안에 Watchdog이 SIGTERM으로 프로세스를 끝냈다. 메모리(RSS 18MB 고정)·스레드 수(1개)에는 변화가 없었다.
- **원인 (추론):** `CPU_MAX_OCCUPY`는 CpuWorker가 부하를 끌어올릴 수 있는 **최고점**이다. Watchdog의 보호 임계치는 약 **50%로 따로 정해져 있다**. 최고점을 50보다 높게(80·100) 주면 부하가 임계치를 넘게 되고, Watchdog이 시스템 보호를 위해 프로세스를 끝낸다. 이 판단은 2-3 표와 4절 After의 `Peak reached (40.00%)` 로그에 근거한 추론이다. 바이너리 내부는 분석하지 않았다.
- **오류가 아니라 보호 조치인 근거:** (1) 종료 직전에 `CPU Threshold Violated!`라는 판단 로그가 먼저 남았다. (2) 종료 신호가 프로그램 오류가 아닌 SIGTERM(정상 종료 요청)이다. (3) 같은 조건에서 매번 같은 지점(부하 50% 초과)에서 결정적으로 재현된다.
- **OS 동작 원리:** 리눅스 스케줄러(CFS)는 실행 가능한 스레드들에 CPU 시간을 나눠 준다. 한 프로세스가 바쁜 반복문으로 CPU를 계속 쓰면 같은 코어를 기다리는 다른 프로세스의 실행 대기 시간이 길어진다. 그래서 응답 지연(Latency)이 생긴다. 이 앱은 워커 `nice=10`으로 우선순위를 낮췄고(`SafetyGuard` 로그), 부하가 임계치를 넘으면 스스로 종료한다. 두 장치 모두 다른 프로세스를 보호하기 위한 것이다.
- **반대 증거와 한계:** 이번 환경에서는 실제 CPU 점유가 낮아 다른 프로세스의 지연이 관측되지 않았다. 그러므로 "시스템 지연이 발생했다"는 관측 사실이 아니라 정책이 막으려는 위험으로 적는다.

## 4. Workaround & Verification (조치 및 검증)

- **임시 조치:** `CPU_MAX_OCCUPY`를 80 → 40으로 내렸다(권장 50 미만). 나머지 조건(`MEMORY_LIMIT=512`, `MULTI_THREAD_ENABLE=false`)은 그대로다.

| 구분 | 실행 ID / 워커 PID | CPU_MAX_OCCUPY | 앱 부하 최댓값 | OS 실측 워커 CPU 최댓값 | 시작 → 끝 (KST) | 생존 시간 / 종료 |
| --- | --- | --- | --- | --- | --- | --- |
| Before | `cpu-before-80` / 6432 | 80% | 50.55% (임계 초과) | 5.0% | 14:45:05.907 → 14:45:42.451 | **36.5초**, WATCHDOG SIGTERM (143) |
| After | `cpu-after-40` / 6938 | 40% | 40.00% (상한에서 멈춤) | 9.0% | 14:45:44.318 → 14:50:46.326 | **302.0초 이상**, 관찰 종료 (124) |

- **After 동작:** 부하가 40%에 닿으면 `Peak reached (40.00%). Starting cooldown...`(app.log.txt 67·106행 등 6회)으로 내려갔다가 `Cooldown complete (5.00%)` 뒤 다시 오르기를 반복했다. `CPU Threshold Violated`는 0건이다. OS 실측 최댓값 9.0%는 같은 시간에 돌던 MemoryWorker의 할당·정리 작업이 포함된 값이다.
- **결과:** 상한을 임계치(50%) 아래로 두자 Watchdog이 발동하지 않았다. 기존 종료 시점(36.5초)의 8배 넘게 살아 있었다. 302초는 관찰 종료로 끊은 하한값이다.
- **근본 해결 제안:**
  1. CPU를 많이 쓰는 반복 연산은 작업 단위로 쪼개고 사이에 양보(`sleep`/`yield`)를 넣어 점유 시간을 제한한다.
  2. 동시에 실행하는 무거운 작업 수를 작업 큐로 제한한다.
  3. 컨테이너·systemd의 CPU 할당량(`cpu.max`, `CPUQuota=`)으로 OS 수준 상한을 함께 둔다.
  4. 관제에는 앱 자체 지표와 OS 지표(`/proc/<pid>/stat`)를 함께 남겨, 이번처럼 두 값이 어긋나는 경우를 바로 알아챌 수 있게 한다.
