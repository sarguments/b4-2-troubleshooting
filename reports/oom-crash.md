[Bug] OOM Crash - 실행 약 33초 만에 MemoryGuard가 워커를 스스로 종료함 (MEMORY_LIMIT=256)

## 1. Description (현상 설명)

- **무엇이 일어났나:** `agent-leak-app`을 `MEMORY_LIMIT=256`으로 실행하면 약 33초 뒤 화면에 `SELF-TERMINATED (Memory Limit Exceeded)`가 찍히고 프로세스가 사라진다. 그동안 별도 입력은 없었다.
- **언제·어디서:** 2026-12-16 14:39:08~14:39:40 KST. Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`(uid 1000). 앱은 제공 ZIP의 `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`)이며 별도 버전 표기는 없다.
- **재현 경로:** 부팅 검사 6단계 통과 → `[ MEMORY ] Limit: 256MB [ WARNING: Recommend Over 256MB ]` → MemoryWorker가 약 3초마다 `Current Heap`을 25MB씩 늘림 → 275MB에서 MemoryGuard가 종료.
- **고정 조건:** `CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=false`, 같은 바이너리·같은 머신. 바꾼 변수는 `MEMORY_LIMIT` 하나다.
- **영향:** 서비스 포트 15034를 쥔 워커가 사라지므로 서비스 전체가 중단된다. 다시 실행해도 같은 시간 뒤 같은 방식으로 죽는다(256MB·128MB 각 1회 재현).

## 2. Evidence & Logs (증거 자료)

### 2-1. monitor.sh 관제 로그 — 워커 RSS가 시간에 비례해 증가

`bin/monitor.sh`는 15034를 LISTEN 중인 PID(=워커)를 골라 1초 구간의 프로세스 CPU와 `VmRSS`, 시스템 전체 CPU·MEM을 한 줄로 남긴다. `bin/collect.sh`가 2초 간격으로 호출했다(한 번 호출에 약 1초가 걸려 실제 간격은 약 3초).

```text
[ evidence/oom-before-256/logs/monitor.log 발췌 ]
[2026-12-16 14:39:09] PID:3825 STATE:S PROC_CPU:0.0% RSS:18MB THREADS:1 SYS_CPU:0.2% SYS_MEM:3.9% DISK_USED:1%
[2026-12-16 14:39:15] PID:3825 STATE:S PROC_CPU:0.0% RSS:68MB THREADS:1 SYS_CPU:0.2% SYS_MEM:4.3% DISK_USED:1%
[2026-12-16 14:39:22] PID:3825 STATE:S PROC_CPU:0.0% RSS:118MB THREADS:1 SYS_CPU:0.2% SYS_MEM:4.6% DISK_USED:1%
[2026-12-16 14:39:28] PID:3825 STATE:S PROC_CPU:4.0% RSS:193MB THREADS:1 SYS_CPU:0.8% SYS_MEM:5.1% DISK_USED:1%
[2026-12-16 14:39:35] PID:3825 STATE:S PROC_CPU:4.0% RSS:243MB THREADS:1 SYS_CPU:0.7% SYS_MEM:5.5% DISK_USED:1%
[2026-12-16 14:39:38] PID:3825 STATE:S PROC_CPU:4.0% RSS:268MB THREADS:1 SYS_CPU:0.7% SYS_MEM:5.6% DISK_USED:1%
```

- 29초 동안 RSS 18MB → 268MB(+250MB, 약 8.6MB/초). 같은 구간 CPU는 0~5%로 안정적이었다.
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

- **런처와 워커:** 같은 이름의 프로세스가 둘이다. 3824(RSS 약 2MB)는 부모 런처이고, 3825는 자식이며 15034를 LISTEN하는 워커(RSS 274,708KiB, `nice=10`)다. 앱 로그의 `Self-terminating process 3825`도 워커 PID와 일치한다. 14:39:40 표본에서는 두 PID가 모두 사라졌다.
- **종료 방식:** 종료 코드 137 = 128 + 9(SIGKILL). 앱이 자기 PID에 SIGKILL을 보낸 것과 맞는다. 머신 메모리 한도(4GiB)에는 한참 못 미쳤으므로 커널 OOM Killer가 개입한 상황은 아니다.

## 3. Root Cause Analysis (원인 분석)

- **관측 사실:** MemoryWorker가 약 3초마다 25MB를 확보하고 해제하지 않았다. OS가 잰 워커 RSS도 같은 속도로 늘었다(앱이 보고한 Heap보다 약 18MB 큰 값으로 함께 움직임. 18MB는 시작 직후의 기본 RSS다). Heap이 한도를 넘은 바로 그 순간(275MB ≥ 256MB) MemoryGuard가 종료 판단과 자가 종료를 기록했다.
- **원인:** 애플리케이션 내부의 **메모리 누수**다. 만든 데이터를 계속 참조한 채 쌓아 두어 RSS가 한쪽 방향으로만 증가한다. 종료 주체는 커널이 아니라 **앱의 메모리 보호 정책(MemoryGuard)**이다. 사용량이 `MEMORY_LIMIT`에 닿으면 시스템 전체가 불안정해지기 전에 스스로 SIGKILL로 끝낸다.
- **OS 동작 원리:** 프로세스는 가상 주소 공간을 받는다. 실제로 손댄 페이지만 물리 메모리에 올라오며, 그 크기가 RSS다. 해제하지 않은 객체는 계속 물리 페이지를 차지한다. 보호 장치가 없으면 결국 시스템 가용 메모리가 고갈되고, 스왑 증가 → 전체 지연 → 커널 OOM Killer 순으로 이어져 다른 프로세스까지 영향을 받는다. MemoryGuard는 이를 앱 단에서 먼저 끊는 장치다.
- **대안 설명 배제:** 페이지 캐시 증가라면 `SYS_MEM`만 오르고 워커 RSS와는 무관해야 한다. 그런데 실제로는 워커 RSS가 직접 늘었다. 커널 OOM이었다면 메모리 한도 근처였어야 하지만, 실제 사용량은 0.27GiB/4GiB였다.

## 4. Workaround & Verification (조치 및 검증)

- **임시 조치:** `MEMORY_LIMIT`을 256 → 512로 올렸다. 나머지 조건(`CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=false`, 바이너리·머신)은 그대로다.

| 구분 | 실행 ID / 워커 PID | MEMORY_LIMIT | 시작 → 끝 (KST) | 생존 시간 | 결과 / 근거 |
| --- | --- | --- | --- | --- | --- |
| Before 1 | `oom-before-128` / 4157 | 128MB | 14:39:44.103 → 14:40:01.425 | **17.3초** | `Memory limit exceeded (150MB >= 128MB)` → SELF-TERMINATED, 종료 코드 137 |
| Before 2 | `oom-before-256` / 3825 | 256MB | 14:39:08.127 → 14:39:40.876 | **32.7초** | `Memory limit exceeded (275MB >= 256MB)` → SELF-TERMINATED, 종료 코드 137 |
| After | `oom-after-512` / 4344 | 512MB | 14:40:03.876 → 14:45:05.883 | **302.0초 이상** | 관찰 시간 상한(300초)까지 생존. CRITICAL 0건, 종료 코드 124(관찰 종료) |

- **결과:** 한도를 올리자 기존 종료 시점(약 33초)의 9배 넘게 살아 있었다. 관찰을 끝낸 시점에도 살아 있었으므로 302초는 하한값이다. 한도와 생존 시간이 비례(128MB → 17초, 256MB → 33초)한다는 점도 "일정한 속도로 쌓이는 누수"라는 판단과 맞는다.
- **After에서 달라진 동작:** 512MB에서는 부팅 화면이 `[ MEMORY ] ... [ OK ]`로 바뀌고 `Scenario Selected: [Healthy System Monitoring]`이 선택됐다. MemoryWorker는 525MB에 닿을 때마다 `Memory Usage Reached Limit (525MB). Starting cleanup...`(app.log.txt 98·148·198·249행, 약 66초 주기 4회)으로 정리했다. 그 결과 워커 RSS는 18MB ↔ 518MB 사이를 오갔다(`oom-after-512/logs/monitor.log`).
- **판정 한계:** After는 한도만 올린 게 아니라 앱이 정상 시나리오로 동작을 바꾼 결과다. 누수 자체가 사라졌다고 보기 어렵다. 같은 누수가 있는 코드에서 한도만 올리면 종료 시점을 늦출 뿐이다.
- **근본 해결 제안:**
  1. 작업 결과를 쌓아 두는 컬렉션에 상한(최대 개수·크기)을 두고, 처리한 항목은 즉시 제거(`del`/`pop`)한다.
  2. 캐시는 LRU 같은 크기 제한 구조로 바꾼다.
  3. 관제에 워커 RSS 증가율(MB/분) 경보를 추가해 한도의 70~80%에 닿기 전에 알린다.
