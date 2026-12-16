[Bug] OOM Crash - 실행 약 33초 만에 MemoryGuard가 워커를 스스로 종료함 (MEMORY_LIMIT=256)

## 1. Description (현상 설명)

`agent-leak-app`을 `MEMORY_LIMIT=256`으로 실행하면 약 33초 뒤 화면에 `SELF-TERMINATED (Memory Limit Exceeded)`가 찍히고 프로세스가 사라진다. 그동안 별도 입력은 없었다. 서비스 포트 15034를 쥔 워커가 사라지므로 서비스 전체가 멈춘다. 256MB와 128MB에서 각 1회씩 실행했으며, 128MB 실행도 17.3초 뒤 같은 방식으로 종료됐다.

흐름은 이렇다. 부팅 검사 6단계를 통과하면 `[ MEMORY ] Limit: 256MB [ WARNING: Recommend Over 256MB ]`가 나오고, MemoryWorker가 약 3초마다 `Current Heap`을 25MB씩 늘린다. 275MB에 도달하자 MemoryGuard가 한도 초과와 자가 종료를 기록했고, 같은 시각 ps 표본에서도 워커가 사라졌다.

- 일시: 2026-12-16 14:39:08~14:39:40 KST
- 환경: Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`(uid 1000)
- 앱: 제공 ZIP의 `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`), 별도 버전 표기 없음
- 공통 조건: `CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=false`, 같은 바이너리·같은 머신. 다만 512MB 실행은 `MEMORY_LIMIT`과 함께 관찰 최대 시간(max 120→300초)과 표본 대기(sample 2→3초)도 달라졌다(4절).

## 2. Evidence & Logs (증거 자료)

### 2-1. monitor.sh 관제 로그 — 워커 RSS가 시간에 따라 증가

`bin/monitor.sh`는 15034를 LISTEN 중인 PID(=워커)를 골라 1초 구간의 프로세스 CPU와 `VmRSS`, 시스템 전체 CPU·MEM을 한 줄로 남긴다. `bin/collect.sh`가 `sample` 초 간격으로 호출한다. 앞선 두 실행은 `sample=2`라 2초마다 호출했고(한 번 호출에 약 1초가 걸려 실제 간격은 약 3초), 512MB 실행은 `sample=3`이라 실제 간격이 약 4~5초였다.

```text
[ evidence/oom-before-256/logs/monitor.log 발췌 ]
[2026-12-16 14:39:09] PID:3825 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.2% SYS_MEM:3.9% DISK_USED:1%
[2026-12-16 14:39:15] PID:3825 STATE:S PROC_CPU:0.0% RSS:68MB THREADS:1 SYS_CPU:0.2% SYS_MEM:4.3% DISK_USED:1%
[2026-12-16 14:39:22] PID:3825 STATE:S PROC_CPU:0.0% RSS:118MB THREADS:1 SYS_CPU:0.2% SYS_MEM:4.6% DISK_USED:1%
[2026-12-16 14:39:25] PID:3825 STATE:S PROC_CPU:5.0% RSS:168MB THREADS:1 SYS_CPU:0.7% SYS_MEM:4.9% DISK_USED:1%
[2026-12-16 14:39:28] PID:3825 STATE:S PROC_CPU:4.0% RSS:193MB THREADS:1 SYS_CPU:0.8% SYS_MEM:5.1% DISK_USED:1%
[2026-12-16 14:39:35] PID:3825 STATE:S PROC_CPU:4.0% RSS:243MB THREADS:1 SYS_CPU:0.7% SYS_MEM:5.5% DISK_USED:1%
[2026-12-16 14:39:38] PID:3825 STATE:S PROC_CPU:4.0% RSS:268MB THREADS:1 SYS_CPU:0.7% SYS_MEM:5.6% DISK_USED:1%
```

- 29초 동안 RSS 18MB → 268MB(+250MB, 약 8.6MB/초). 같은 구간에 측정한 워커의 CPU 사용률은 0~5%였다.
- `SYS_MEM`은 VM 전체(16,064MiB) 기준이라 3.9% → 5.6%로만 움직인다. 증가 패턴은 워커 RSS 열에서 읽어야 한다.
- 14:39:38 이후 표본이 없다. 다음 호출이 `Process exited during sample: 3825`를 남겼다(`monitor.err`).

### 2-2. 프로그램 실행 로그 — 종료 직전·직후

```text
[ evidence/oom-before-256/app.log.txt 40~49행 ]
2026-12-16 14:39:37,801 [INFO] [MemoryWorker] Current Heap: 250MB
2026-12-16 14:39:40,856 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-16 14:39:40,857 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-16 14:39:40,857 [CRITICAL] [MemoryGuard] Self-terminating process 3825 to prevent system instability.
>>> [SYSTEM] SELF-TERMINATED (Memory Limit Exceeded) <<<
Script done on 2026-12-16 14:39:40+09:00 [COMMAND_EXIT_CODE="137"]
```

### 2-3. 시스템 도구 출력

```text
[ evidence/oom-before-256/ps.log 마지막 두 표본 ]  ps -p 3824,3825 -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm
## 2026-12-16 14:39:37
    PID    PPID STAT     ELAPSED %CPU %MEM   RSS NLWP  NI COMMAND
   3824    3823 Ss+        00:30  0.1  0.0  2196    1   0 agent-leak-app
   3825    3824 SN+        00:30  1.4  1.6 274708   1  10 agent-leak-app
## 2026-12-16 14:39:40
    PID    PPID STAT     ELAPSED %CPU %MEM   RSS NLWP  NI COMMAND
```

- 같은 이름의 프로세스가 둘이다. 3824(RSS 약 2MB)는 부모 런처이고 3825는 15034 포트를 연 자식 워커(RSS 274,708KiB, `nice=10`)다. 14:39:40에 시작한 수집 묶음에서는 `ps`에 두 PID가 모두 나오지 않았다.
- 종료 코드 137은 128 + 9(SIGKILL)와 일치한다. 코드만으로 신호를 보낸 주체를 알 수는 없다. 앱이 남긴 `Self-terminating process 3825`와 워커 PID가 일치해 MemoryGuard의 자가 종료로 해석했다.

## 3. Root Cause Analysis (원인 분석)

256MB 실행에서 MemoryWorker가 보고한 힙은 약 3초마다 25MB씩 늘었다. 14:39:37~38에는 힙이 250MB, 워커 RSS가 268MB였다. 두 값의 차이는 시작 직후의 RSS인 18MB와 비슷했다. 힙이 275MB가 되자 MemoryGuard가 한도 초과와 자가 종료를 기록했다. 128MB 실행에서는 힙이 150MB에 이르렀을 때 같은 로그가 남았다.

RSS는 프로세스의 가상 메모리 중 실제 물리 메모리에 올라와 있는 부분이다. 힙과 RSS가 함께 늘었고 종료 전까지 줄어든 구간이 없어 메모리 누수를 의심했다. 어떤 객체가 남았는지, 참조를 해제하지 않은 것이 원인인지는 이 로그로 알 수 없다.

메모리 사용량이 계속 늘면 다른 프로세스가 쓸 수 있는 공간도 줄어든다. 다만 워커 RSS는 실습 환경 전체의 메모리 사용량이 아니다. 커널 OOM 여부를 판단할 때 워커 RSS와 4GiB 제한만 비교하지 않고, 이번에는 워커 PID를 명시한 앱의 자가 종료 기록을 근거로 삼았다.

## 4. Workaround & Verification (조치 및 검증)

`MEMORY_LIMIT`을 256 → 512로 올렸다. 나머지 조건(`CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=false`, 바이너리·머신)은 그대로지만, 512MB 실행은 관찰 최대 시간(max 120→300초)과 표본 대기(sample 2→3초)도 달라졌다(`conditions.txt`). 세 실행의 차이를 `MEMORY_LIMIT` 하나의 효과로 해석할 수는 없다.

| 구분 | 실행 ID / 워커 PID | MEMORY_LIMIT | 시작 → 끝 (KST) | 경과 시간 | 결과 / 근거 |
| --- | --- | --- | --- | --- | --- |
| Before 1 | `oom-before-128` / 4157 | 128MB | 14:39:44.103 → 14:40:01.425 | **17.3초** | `Memory limit exceeded (150MB >= 128MB)` → SELF-TERMINATED, 종료 코드 137 |
| Before 2 | `oom-before-256` / 3825 | 256MB | 14:39:08.127 → 14:39:40.876 | **32.7초** | `Memory limit exceeded (275MB >= 256MB)` → SELF-TERMINATED, 종료 코드 137 |
| After | `oom-after-512` / 4344 | 512MB | 14:40:03.876 → 14:45:05.883 | **302.0초** | 300초 제한으로 관찰 종료(코드 124). `CRITICAL` 0건, 메모리 정리 4회, 마지막 힙 275MB |

128MB와 256MB는 각 1회씩 측정했다. 두 결과만으로 한도에 비례해 생존 시간이 늘어난다고 보기는 어렵다. 512MB에서는 300초 제한까지 MemoryGuard의 자가 종료 기록이 없었다. `elapsed=302.0`은 실행기가 종료 처리를 마칠 때까지 걸린 시간이다.

512MB에서는 부팅 화면에 `Scenario Selected: [Healthy System Monitoring]`이 나타났고 워커 스레드는 1개에서 3개로 늘었다. 힙이 설정값보다 큰 525MB에 이르렀을 때 앱은 종료하는 대신 메모리를 정리했다. `app.log.txt`의 98·148·198·249행에 약 66초 간격으로 `Starting cleanup...`이 찍혔다. 정리 후 힙은 25MB부터 다시 늘었고 마지막 기록은 275MB였다.

워커 RSS도 같은 흐름을 보였다. [관제 로그](../evidence/oom-after-512/logs/monitor.log)에서 첫 정리 직후인 14:41:08에는 18MB였다. 14:42:12에는 518MB까지 올랐다가 다음 표본인 14:42:16에 118MB로 내려갔다.

설정값에 따라 앱의 동작 자체가 달라졌다. 512MB에서 종료를 피한 것은 확인했지만, 한도만 올리면 같은 누수의 진행이 늦어지거나 누수가 해결된다는 뜻은 아니다.

근본 해결 제안:
1. 작업 결과를 쌓아 두는 컬렉션에 상한(최대 개수·크기)을 두고, 처리한 항목은 즉시 제거(`del`/`pop`)한다.
2. 캐시는 LRU 같은 크기 제한 구조로 바꾼다.
3. 관제에 워커 RSS 증가율(MB/분) 경보를 추가해 한도의 70~80%에 닿기 전에 알린다.
