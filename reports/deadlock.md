[Bug] Deadlock - 멀티스레드 모드에서 두 워커 스레드가 서로의 락을 기다리며 프로세스가 무응답 상태로 멈춤

## 1. Description (현상 설명)

- **무엇이 일어났나:** `MULTI_THREAD_ENABLE=true`로 실행하면 시작 약 7초 뒤부터 프로세스는 살아 있다. 그러나 로그가 한 줄도 더 쓰이지 않고 CPU·메모리 변화도 없는 무응답 상태가 관찰 종료(약 3분)까지 이어진다. 종료 메시지나 오류 메시지는 없다.
- **언제·어디서:** 2026-12-16 14:50:46~14:53:48 KST. Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`. 앱은 `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`)이다.
- **재현 경로:** 부팅 화면 `[ THREAD ] Concurrency: True [ WARNING ]`, `SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.` → 워커 스레드 2개가 각각 락 하나씩 획득 → 2초 뒤 서로 상대의 락을 요청 → `WAITING ... (Status: BLOCKED)` 두 줄을 마지막으로 정지.
- **고정 조건:** `MEMORY_LIMIT=512`, `CPU_MAX_OCCUPY=40`, 같은 바이너리·같은 머신. 바꾼 변수는 `MULTI_THREAD_ENABLE` 하나다.
- **영향:** 프로세스가 살아 있고 15034 포트도 열려 있어서 "프로세스 존재 여부"만 보는 관제로는 정상처럼 보인다. 하지만 실제 작업은 전혀 진행되지 않는다. 자동 복구되지 않으므로 사람이 알아채기 전까지 서비스가 멈춰 있는, 발견하기 어려운 장애다.

## 2. Evidence & Logs (증거 자료)

### 2-1. PID 존재 증거

```text
[ evidence/dl-before-true/deadlock-evidence.txt 캡처 1 (14:51:26) ]
$ ps -ef | grep [a]gent-leak
agent  9077  9076  0 14:50 pts/1  00:00:00 /home/agent/agent_home/bin/agent-leak-app   ← 런처
agent  9078  9077  0 14:50 pts/1  00:00:00 /home/agent/agent_home/bin/agent-leak-app   ← 워커
$ pstree -p -t 9077
agent-leak-app(9077)---agent-leak-app(9078)-+-{agent-leak-app}(9158)
                                            `-{agent-leak-app}(9159)
```

캡처 2(14:52:21)에서도 같은 PID 9077·9078과 스레드 9158·9159가 그대로 존재했다. 관찰 종료 직전 표본(14:53:44, `threads.log`)까지도 그대로다.

### 2-2. CPU·메모리 변화 정체 증거

```text
[ 캡처 1 (14:51:26) ]  ps -L -p 9078 -o pid,lwp,stat,pcpu,time,wchan:20
    PID     LWP STAT %CPU     TIME WCHAN
   9078    9078 SNl+  0.1 00:00:00 futex_wait
   9078    9158 SNl+  0.0 00:00:00 futex_wait
   9078    9159 SNl+  0.0 00:00:00 futex_wait

[ 캡처 1 ]  top -H -b -n 2 -d 5 -p 9078 중 스레드 행 (캡처 1·2의 4개 화면 모두 %CPU·TIME+ 같음, RES만 18,676→18,668KiB)
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
   9078 agent     30  10  175780  18676  10188 S   0.0   0.1   0:00.04 agent-l+
   9158 agent     30  10  175780  18676  10188 S   0.0   0.1   0:00.00 agent-l+
   9159 agent     30  10  175780  18676  10188 S   0.0   0.1   0:00.00 agent-l+

[ 캡처 1 → 캡처 2, 55초 차이 ]  /proc/9078/status
State: S (sleeping)          → State: S (sleeping)
VmRSS: 18676 kB              → VmRSS: 18668 kB
voluntary_ctxt_switches: 19  → voluntary_ctxt_switches: 19
```

- 세 스레드 모두 `S`(잠듦) 상태이고, 커널 대기 위치가 `futex_wait`(락·조건 변수를 기다리는 커널 함수)다.
- 누적 CPU 시간(`TIME+`)이 0:00.04·0:00.00에서 한 번도 늘지 않았다. 스스로 CPU를 양보한 횟수(`voluntary_ctxt_switches`)도 55초 동안 19회 그대로다. 즉 **그사이 한 번도 깨어나지 않았다**. 바쁘게 도는 무한 루프(그러면 CPU가 100% 가까이 찍힘)와도, 단순히 느린 처리와도 다르다.
- `monitor.sh` 관제(`logs/monitor.log`, 약 3초 간격): 14:50:56 이후 53개 표본 전부 `PROC_CPU:0.0%`, `RSS:17~18MB`, `THREADS:3`이다.

### 2-3. 마지막 로그 지점

```text
[ evidence/dl-before-true/app.log.txt 33~43행 발췌, 날짜·로그 수준·[AgentWorker] 표기 생략 ]
14:50:53,502 [Worker-Thread-1] Process Started. Attempting to lock [Shared_Memory_A]...
14:50:53,503 [Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
14:50:53,504 [Worker-Thread-2] Process Started. Attempting to lock [Socket_Pool_B]...
14:50:53,504 [Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
14:50:53,504 [AgentWorker] Waiting for worker threads to complete transactions...
14:50:55,515 [Worker-Thread-1] Need resource [Socket_Pool_B] to finish job.
14:50:55,515 [Worker-Thread-2] Need resource [Shared_Memory_A] to write logs.
14:50:55,515 [Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
14:50:55,515 [Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)   ← 마지막 줄
```

- 로그 파일 `logs/agent_app.log`의 수정 시각은 캡처 1·2 모두 `14:50:55.516`, 크기 1,517바이트로 같다. 관찰 종료(14:53:48)까지 **약 173초 동안 새 기록이 0줄**이다. 출력은 가상 터미널(`script`)로 받아 버퍼링 때문에 로그가 늦게 나오는 경우를 배제했다. 같은 방식으로 받은 다른 실행에서는 로그가 즉시 기록됐다.

## 3. Root Cause Analysis (원인 분석)

### 스레드·락 대기 관계 (로그에서 직접 읽은 관계)

| 스레드 | 이미 보유한 락 | 추가로 기다리는 락 | 그 락의 보유자 | 근거 |
| --- | --- | --- | --- | --- |
| Worker-Thread-1 | `Shared_Memory_A` (14:50:53.503 획득) | `Socket_Pool_B` | Worker-Thread-2 | app.log.txt 34·40·42행 |
| Worker-Thread-2 | `Socket_Pool_B` (14:50:53.504 획득) | `Shared_Memory_A` | Worker-Thread-1 | app.log.txt 37·41·43행 |
| 메인(AgentWorker) | — | 두 워커의 종료(join) | Worker-Thread-1·2 | app.log.txt 39행 `Waiting for worker threads...` |

- 대기 관계를 따라가면 **Thread-1 → (Socket_Pool_B) → Thread-2 → (Shared_Memory_A) → Thread-1**로 출발점에 돌아온다. 이것이 순환 대기다. 메인 스레드는 이 두 스레드가 끝나기를 기다리므로 함께 멈춘다. 그래서 세 스레드가 모두 `futex_wait`에 있다.
- 로그에 스레드 이름만 있고 OS 스레드 ID(TID)는 없다. 그래서 9158·9159가 각각 Thread-1·2 중 어느 쪽인지는 확인하지 않았다. 스택 추적 도구로 바이너리 내부를 들여다보는 것은 원문의 역공학 금지에 걸릴 수 있어서 쓰지 않았다.

### 교착상태 4대 조건 대조

| 조건 | 이 사건에서의 근거 |
| --- | --- |
| 상호 배제 | 각 자원은 한 스레드만 쥘 수 있다(`LOCK ACQUIRED ... (Holding...)`, `Strict resource locking is enabled`). |
| 점유 대기 | 각 스레드가 자기 락을 놓지 않은 채 다른 락을 요청했다(`Need resource ...` 다음 `WAITING ...`). |
| 비선점 | 대기 중에 락을 빼앗기거나 시간 초과로 놓는 기록이 없고, 173초 동안 상태가 변하지 않았다. |
| 순환 대기 | Thread-1 → Thread-2 → Thread-1 (위 표). |

- **결론:** 네 조건이 모두 성립해 두 워커 스레드가 서로의 락을 영원히 기다리는 **교착상태(Deadlock)**다. 식사하는 철학자 문제에서 두 철학자가 각자 왼쪽 포크를 들고 오른쪽 포크를 기다리는 상황과 같은 구조다.
- **대안 설명 배제:**
  - 정상 유휴 상태: 같은 조건에서 `false`로 바꾸면 로그가 계속 쓰인다(4절).
  - 긴 I/O 대기: 대기 위치가 네트워크·디스크(`do_select` 등)가 아니라 `futex_wait`다.
  - 단순 락 경합: 경합이라면 결국 한쪽이 진행해 로그가 다시 나와야 하는데, 173초 동안 0줄이었다.

## 4. Workaround & Verification (조치 및 검증)

- **임시 조치:** `MULTI_THREAD_ENABLE`을 `true` → `false`로 바꿔 동시 실행을 끄고 같은 시간 동안 관찰했다.

| 구분 | 실행 ID / 워커 PID | MULTI_THREAD_ENABLE | 관찰 시작 → 끝 (KST) | 스레드 상태 | 로그 진행 | 결과 |
| --- | --- | --- | --- | --- | --- | --- |
| Before | `dl-before-true` / 9078 | true | 14:50:46 → 14:53:48 | 3개 모두 `futex_wait`, CPU 시간 증가 0 | 15줄, 14:50:55 이후 0줄 | **Deadlock 재현** |
| After | `dl-after-false` / 10758 | false | 14:53:48 → 14:56:50 | 작업 스레드가 `do_select`(일정 간격 대기)로 깨어났다 잠들기를 반복 | 147줄, 마지막 14:56:45 | **회피**, 스케줄러 작업 3개 모두 `Task Completed`, `WAITING/BLOCKED/LOCK` 0건 |

- After 로그는 `Scenario Selected: [Healthy System Monitoring]`(app.log.txt 31행) → `All tasks completed.`(53행)로 이어졌다. 이후에도 MemoryWorker·CpuWorker 기록이 관찰 끝까지 계속 쌓였다. 워커 RSS도 18MB → 268MB로 움직였다(`dl-after-false/logs/monitor.log`).
- **판정 한계:** `false`는 교착이 생기는 동시 실행 경로 자체를 끈 것이다. 락 순서 문제를 고친 것이 아니며, 그 대가로 동시 처리 성능을 포기한다.
- **근본 해결 제안:**
  1. **락 획득 순서 통일:** 모든 스레드가 `Shared_Memory_A` → `Socket_Pool_B` 순서로만 잡게 하면 순환 대기가 생길 수 없다.
  2. **시간 제한 획득:** `lock.acquire(timeout=…)`이 실패하면 이미 잡은 락을 풀고 잠시 뒤 다시 시도한다. 이렇게 점유 대기를 깬다.
  3. **임계 구역 축소:** 락을 쥔 채 다른 자원을 요청하지 않도록 작업을 나누고, `with` 문으로 예외가 나도 락이 해제되게 한다.
  4. **관제 보강:** PID 존재만 보지 말고 "마지막 로그 시각"과 스레드 CPU 시간 증가를 함께 감시한다. 정상 주기(약 3초)의 수십 배 동안 둘 다 멈추면 경보를 낸다.
