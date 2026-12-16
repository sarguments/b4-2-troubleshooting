[Bug] CPU Latency - CpuWorker 부하 50% 초과 표본 직후 Watchdog SIGTERM으로 워커가 종료됨 (CPU_MAX_OCCUPY=80)

## 1. Description (현상 설명)

`CPU_MAX_OCCUPY=80`으로 실행했는데 앱이 표시한 부하는 80%에 닿지 못했다. CpuWorker의 `Current Load`가 5.00%에서 50.55%까지 오른 뒤 Watchdog의 SIGTERM 메시지가 찍혔다. 15034 포트를 열고 있던 워커가 종료되면서 서비스도 멈췄다.

실행 시작부터 종료까지는 36.5초였다. 부팅 검사를 마치고 CpuWorker가 시작된 14:45:08.037부터 마지막 부하 기록까지는 약 34초다. 부팅 화면에는 설정값과 함께 `[ CPU ] Limit: 80% [ WARNING: Recommend Under 50% ]`가 표시됐다.

- 일시: 주 분석 실행 `cpu-before-80`은 2026-12-16 14:45:05.907~14:45:42.451 KST이다. 탐색 실행 `probe2`·`probe3`은 같은 날 14:31~14:33 KST이다.
- 환경: Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`이다.
- 앱: `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`)이다.
- 고정 조건: `MEMORY_LIMIT=512`, `MULTI_THREAD_ENABLE=false`, 같은 바이너리·같은 머신이다. 전후 비교에서 바꾼 앱 설정은 `CPU_MAX_OCCUPY` 하나다.

## 2. Evidence & Logs (증거 자료)

### 2-1. 앱이 보고한 CPU 부하 급상승 구간

```text
[ evidence/cpu-before-80/app.log.txt 31~49행 발췌(일부 행 생략) ]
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

- CpuWorker 시작부터 약 34.3초 동안 부하가 5.00%에서 50.55%로 약 10배 올랐고, 14:45:17~14:45:36(18.7초)에는 12.45%에서 45.59%까지 33.1%p 상승했다.
- 종료 코드 143은 128+15, 곧 SIGTERM을 뜻하며 앱 로그의 `WATCHDOG ... (SIGTERM)` 문구와 일치한다. 직전에 `CPU Threshold Violated!` 판단 로그가 남았고, 같은 바이너리의 세 번의 실행 모두 부하 표본이 50%를 넘은 직후 종료 코드 143으로 끝났다.

### 2-2. 같은 시간대 monitor.sh 관제와 top·ps 출력

```text
[ evidence/cpu-before-80/logs/monitor.log 발췌 ]  1초 구간 측정(조건 sample=1s, 기록은 약 2~3초 간격)
[2026-12-16 14:45:07] PID:6432 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.2% SYS_MEM:4.0% DISK_USED:1%
[2026-12-16 14:45:20] PID:6432 STATE:S PROC_CPU:2.0% RSS:18MB THREADS:1 SYS_CPU:0.7% SYS_MEM:4.1% DISK_USED:1%
[2026-12-16 14:45:27] PID:6432 STATE:S PROC_CPU:3.0% RSS:18MB THREADS:1 SYS_CPU:0.8% SYS_MEM:4.1% DISK_USED:1%
[2026-12-16 14:45:36] PID:6432 STATE:S PROC_CPU:5.0% RSS:18MB THREADS:1 SYS_CPU:0.8% SYS_MEM:4.0% DISK_USED:1%
[2026-12-16 14:45:40] PID:6432 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.3% SYS_MEM:4.0% DISK_USED:1%

[ evidence/cpu-before-80/top.log 14:45:39 블록(내부 top 시각 14:45:41) ]  top -b -n 1 -p 6432
%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni,100.0 id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
   6432 agent     30  10   28316  18700  10208 S   0.0   0.1   0:00.32 agent-l+

[ evidence/cpu-before-80/ps.log 14:45:39 블록 ]  ps -p 6431,6432 -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm
   6431    6430 Ss+        00:34  0.1  0.0  2196    1   0 agent-leak-app   ← 런처
   6432    6431 SN+        00:34  0.9  0.1 18700    1  10 agent-leak-app   ← 워커(15034 LISTEN)
## 2026-12-16 14:45:44 worker 6432 gone
```

- `monitor.sh`는 `ss -ltnp`로 15034를 LISTEN하는 PID를 골라 런처 6431이 아닌 워커 6432를 추적했다. `SYS_CPU`는 `/proc/stat`의 전체 `cpu` 행을 기준으로 한 값이며, 2코어 제한을 분모로 계산한 값으로 단정하지 않는다. 대상 워커 CPU인 `PROC_CPU`는 1코어=100% 기준으로 따로 기록했다.
- 관제 최대 `PROC_CPU`는 14:45:36의 5.0%이고, 이때 앱 부하 로그는 45.59%(14:45:36.097)였다. 앱 최고치 50.55%는 14:45:42.333으로 약 6초 뒤이며, 마지막 관제 표본은 14:45:40의 0.0%다. 따라서 50.55% 기록 시점의 OS 표본은 없다. `SYS_CPU` 최대는 0.8%(14:45:27·14:45:36)이고, 14:45:39 블록의 `top`은 0.0%, `ps` 누적 평균은 0.9%(etime 34초)다. 같은 블록의 `TIME+` 0:00.32는 워커가 34초 동안 쓴 누적 CPU 시간이다.
- 앱의 `Current Load`는 앱이 남기는 지표이고, OS 값은 측정 방식이 다르다(monitor 1초 구간 평균, top 단발 순간 표본, ps 경과 시간 누적 평균). 서로 대체하거나 같은 시점의 값으로 직접 비교하지 않는다.

### 2-3. 보조 증거: `explore/probe3`의 순간 top 표본 (CPU_MAX_OCCUPY=100, PID 1022)

```text
[ evidence/explore/probe3/top.log 82~108행 발췌 ]
## 2026-12-16 14:33:05
top - 14:33:06 up 5 min,  0 user,  load average: 0.00, 0.00, 0.00
   1022 agent     30  10   29340  18592  10140 S   0.0   0.1   0:00.21 agent-l+
## 2026-12-16 14:33:07
top - 14:33:08 up 5 min,  0 user,  load average: 0.00, 0.00, 0.00
   1022 agent     30  10   29340  18592  10140 R  30.0   0.1   0:00.24 agent-l+
## 2026-12-16 14:33:09
top - 14:33:11 up 5 min,  0 user,  load average: 0.00, 0.00, 0.00
   1022 agent     30  10   29340  18592  10140 S   0.0   0.1   0:00.26 agent-l+

[ evidence/explore/probe3/logs/monitor.log ]  조건 sample=1s, 1초 구간 표본
[2026-12-16 14:33:06] PID:1022 STATE:S PROC_CPU:4.0% RSS:18MB THREADS:1 SYS_CPU:1.3% SYS_MEM:3.8% DISK_USED:1%
```

- 같은 실행의 `monitor.log`에서 `PROC_CPU`는 14:33:06에 4.0%였고 나머지 표본은 0~3.0%였다. `ps.log`의 PID 1022는 첫 표본에서 3.9%, 이후에는 0.7~1.4%였다. 14:33:09에 시작한 묶음에서 마지막으로 1.0%가 찍혔고 14:33:12에는 워커가 사라졌다.
- `top.log`의 14:33:05·14:33:07·14:33:09 묶음에서 워커 CPU가 0.0% → 30.0%(R 상태) → 0.0%로 변했다. `top` 화면 시각은 각각 14:33:06·14:33:08·14:33:11이다. 짧은 CPU 사용 구간을 포착했을 가능성이 있지만 1초 관제 표본의 최댓값은 4.0%였다.
- 앱 부하는 14:33:12.049에 59.00%를 기록했다. 14:33:12.150에 `CPU Threshold Violated!`가 찍힌 뒤 Watchdog의 SIGTERM 메시지가 이어졌다. `result.txt`에는 종료 코드 143과 경과 시간 27.2초가 남았다.

### 2-4. 임계치 비교 (탐색 실행 포함)

| 실행 ID | CPU_MAX_OCCUPY | 종료 직전 부하 | 생존 시간 | 종료 |
| --- | --- | --- | --- | --- |
| `explore/probe2` | 80% | 52.24% | 45.9초 | WATCHDOG SIGTERM, 143 |
| `explore/probe3` | 100% | 59.00% | 27.2초 | WATCHDOG SIGTERM, 143 |
| `cpu-before-80` | 80% | 50.55% | 36.5초 | WATCHDOG SIGTERM, 143 |

- 세 실행 모두 앱 부하 표본이 50%를 넘은 직후 `CPU Threshold Violated!`와 WATCHDOG SIGTERM 로그가 남았고 종료 코드는 143이었다. 앱 부하 로그 간격이 약 3.1초라 50%를 넘은 정확한 순간은 이 해상도보다 정밀하지 않다.
- 부팅 화면의 `Recommend Under 50%`와 방향은 맞지만, 정확한 임계값이 50%라는 가설과 Watchdog 내부 동작은 바이너리 분석 없이 확인하지 않았다.

## 3. Root Cause Analysis (원인 분석)

`cpu-before-80`에서 마지막 부하 기록(14:45:42.333)과 임계치 초과 경고(14:45:42.434)의 차이는 약 0.1초였다. Watchdog이 SIGTERM을 알린 뒤 14:45:42.451에 실행이 끝났다. 이때까지 관제 표본에서 워커 RSS는 18MB, 스레드는 1개였고 `SYS_MEM`은 4.0~4.1%였다.

앱이 예기치 않게 멈췄다기보다 보호 절차에 따라 종료됐다고 봤다. 설정을 80%와 100%로 바꿔도 경고와 종료 순서는 같았고, 40%에서는 앱이 부하를 스스로 낮췄다. `CPU_MAX_OCCUPY`는 앱이 부하를 올릴 상한으로 보인다. Watchdog의 판단 기준은 별개라는 해석이 이 차이를 설명한다. 신호를 보낸 프로세스까지 추적하지는 않았다.

리눅스에서는 같은 코어에서 실행할 수 있는 스레드들이 CPU 시간을 나눠 쓴다. 한 작업이 CPU를 오래 차지하면 다른 작업의 대기 시간이 늘어 응답이 늦어질 수 있다. 이 앱은 워커의 우선순위를 낮췄다(`SafetyGuard` 로그, `ps`의 `NI` 값 10). 이번 실험에서는 지속적인 CPU 과점유를 관측하지 못했고 다른 작업의 응답 시간도 측정하지 않았다.

## 4. Workaround & Verification (조치 및 검증)

`CPU_MAX_OCCUPY`를 80 → 40으로 내렸다(부팅 안내 `Recommend Under 50%`, `[ CPU ] Limit: 40% [ OK ]`). 앱 조건인 `MEMORY_LIMIT=512`, `MULTI_THREAD_ENABLE=false`는 그대로지만, 수집 설정은 `max` 120→300초, 수집 사이 대기 1→3초로 달랐다. 관제 자체 측정 구간은 전후 모두 1초이다.

| 구분 | 실행 ID / 워커 PID | CPU_MAX_OCCUPY | 앱 부하 최댓값 | 관제 최대 / top 최대 / ps 처음 → 마지막 | 시작 → 끝 (KST) | 실행기 경과 시간 / 종료 |
| --- | --- | --- | --- | --- | --- | --- |
| Before | `cpu-before-80` / 6432 | 80% | 50.55% (임계 초과) | 5.0% / 0.0% / 3.1%(초기 1초)→0.9%(34초) | 14:45:05.907 → 14:45:42.451 | **36.5초**, WATCHDOG SIGTERM (143) |
| After | `cpu-after-40` / 6938 | 40% | 40.00% (상한에서 멈춤) | 9.0% / 50.0% / 3.9%(초기 1초)→1.7%(4분 58초) | 14:45:44.318 → 14:50:46.326 | **302.0초**(스크립트 경과), 관찰 종료 (124) |

- 측정 방식이 다르므로 같은 도구의 값끼리 비교한다. `monitor.sh`는 `/proc/<pid>/stat`에서 1초간 사용한 CPU 시간을 구한다. `top`은 한 화면씩 따로 수집했고, `ps`는 프로세스가 시작한 뒤의 누적 평균을 보여 준다.
- Before의 5.0%는 14:45:36 표본이고 앱 최고 50.55%(14:45:42.333)와 약 6초 차이다. 14:45:39 블록 top은 0.0%, ps 0.9%, `TIME+` 0:00.32(34초 누적)다.
- After에서는 앱 부하가 40%에 도달한 뒤 5%로 내려가는 과정이 6회 반복됐다(`app.log.txt`의 `Peak reached` 67·106·155·183·214·255행, `Cooldown complete` 80·125·168·196·233·270행). `CPU Threshold Violated!`와 `WATCHDOG` 기록은 없었다.
- 같은 기간 MemoryWorker는 힙 메모리를 25MB에서 525MB까지 늘렸다가 정리했다. 관제 표본에서 스레드 수는 1~3개, RSS는 18~518MB였다. OS가 측정한 프로세스 CPU에는 CpuWorker와 MemoryWorker 작업이 함께 잡힐 수 있다.
- After에서 `top` 화면 시각 기준 14:46:45에 40.0%, 14:50:38에 50.0%가 찍혔다. 1초 구간을 측정한 `monitor.log`의 최댓값은 9.0%(14:48:39)였고, 실행 시작부터의 평균을 보여 주는 `ps`는 첫 표본 3.9% 이후 1.5~2.0%였다.
- `cpu-after-40`은 300초 제한에 걸려 관찰을 마쳤다(`result.txt`의 `exit=124`). Watchdog 종료 기록은 없었다. 302.0초는 실행기가 종료 처리를 마칠 때까지 걸린 시간이다.

근본 해결 제안:
1. CPU를 많이 쓰는 반복 연산은 작업 단위로 쪼개고 사이에 양보(`sleep`/`yield`)를 넣어 점유 시간을 제한한다.
2. 동시에 실행하는 무거운 작업 수를 작업 큐로 제한한다.
3. 컨테이너·systemd의 CPU 할당량(`cpu.max`, `CPUQuota=`)으로 OS 수준 상한을 함께 둔다.
4. 관제에는 앱 자체 지표와 OS 지표(`/proc/<pid>/stat`)를 함께 남기고, 표본 방식·구간을 기록해 이번처럼 측정 시점과 방식이 다른 값을 구분할 수 있게 한다.
