[Bug] Deadlock - 멀티스레드 모드에서 두 워커 스레드가 서로의 락을 기다리며 프로세스가 무응답 상태로 멈춤

## 1. Description (현상 설명)

`MULTI_THREAD_ENABLE=true`로 14:50:46.348에 실행을 시작했다. 약 7초 뒤 두 워커 스레드가 각각 락을 잡았다. 시작 후 약 9초가 지난 14:50:55.515에 서로의 락을 기다린다는 메시지가 찍혔다. 이후 프로세스는 남아 있었지만 작업 완료, 오류, 종료 메시지는 모두 없었다.

15034 포트를 연 프로세스가 계속 남아 있어 PID와 포트만 확인하면 작업이 멈춘 사실을 놓치기 쉽다.

부팅 화면에는 `[ THREAD ] Concurrency: True [ WARNING ]`와 `SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.`가 나온다. 이어 워커 스레드 2개가 각각 락 하나씩을 잡고, 약 2초 뒤에 서로 상대의 락을 요청한다. `WAITING ... (Status: BLOCKED)` 두 줄을 마지막으로 로그가 멈춘다.

- 일시: 2026-12-16 14:50:46.348~14:53:48 KST. 실행기 경과 시간 182초에는 180초 제한 이후의 종료 처리도 포함된다.
- 환경: Ubuntu 24.04.5 LTS x86_64(OrbStack 격리 머신, CPU 2개·메모리 4GiB 제한), 일반 사용자 `agent`
- 앱: `agent-leak-app-x86`(SHA-256 `7e0a19cf…3bb3e40`)
- 고정 조건: `MEMORY_LIMIT=512`, `CPU_MAX_OCCUPY=40`, 같은 바이너리·같은 머신. 바꾼 변수는 `MULTI_THREAD_ENABLE` 하나다.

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
- 55초 간격으로 비교한 누적 CPU 시간(`TIME+`)은 메인 스레드가 0:00.04, 두 워커 스레드가 각각 0:00.00으로 그대로였다. CPU를 계속 쓰는 무한 루프와는 다른 양상이다. `/proc/9078/status`의 `voluntary_ctxt_switches`도 두 번 모두 19였다. 이 값은 메인 스레드의 자발적 문맥 전환 횟수라 다른 스레드가 깨어났는지까지 알려 주지는 않는다.
- `logs/monitor.log`에서 14:50:56 이후 약 3초 간격으로 수집한 53개 표본은 모두 `PROC_CPU:0.0%`, `THREADS:3`이었다. RSS는 17~18MB였다.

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

- 로그 파일 `logs/agent_app.log`의 수정 시각은 캡처 1·2 모두 `14:50:55.516`, 크기 1,517바이트로 같다. 마지막 로그 시각 14:50:55.515부터 관찰 종료(14:53:48)까지 약 173초 동안 새 기록이 0줄이다. 이 173초는 기록 종료 시각부터 관찰 종료까지의 간격이며, 14:50:56 이후 관제 표본 53개와 구분해 읽어야 한다. 출력은 가상 터미널(`script`)로 받았으므로 버퍼링 때문에 로그가 늦게 보이는 경우는 아니라고 판단했다. 같은 방식으로 받은 다른 실행에서는 로그가 즉시 기록됐다.

## 3. Root Cause Analysis (원인 분석)

### 스레드·락 대기 관계 (로그에서 직접 읽은 관계)

| 스레드 | 이미 보유한 락 | 추가로 기다리는 락 | 그 락의 보유자 | 근거 |
| --- | --- | --- | --- | --- |
| Worker-Thread-1 | `Shared_Memory_A` (14:50:53.503 획득) | `Socket_Pool_B` | Worker-Thread-2 | app.log.txt 34·40·42행 |
| Worker-Thread-2 | `Socket_Pool_B` (14:50:53.504 획득) | `Shared_Memory_A` | Worker-Thread-1 | app.log.txt 37·41·43행 |
| 메인(AgentWorker) | — | 두 워커 스레드의 작업 완료 | Worker-Thread-1·2 | app.log.txt 39행 `Waiting for worker threads to complete transactions...` |

- 대기 관계를 따라가면 **Thread-1 → (Socket_Pool_B) → Thread-2 → (Shared_Memory_A) → Thread-1**로 출발점에 돌아온다. 이 관계가 순환 대기다. 메인 스레드는 로그에서 두 워커의 작업 완료를 기다리는 상태이며, 세 스레드 모두 `futex_wait`에 있는 관찰과 맞아떨어진다.
- 로그에는 스레드 이름만 있고 OS 스레드 ID(TID)는 없다. 그래서 이 실행의 9158·9159가 각각 어느 워커인지는 로그로 알 수 없다. 같은 조건으로 다시 실행해 스택에서 이름과 TID를 연결했다(아래 절).

### 스레드별 스택 확인 (2026-12-17 재실행)

같은 조건(`MEMORY_LIMIT=512`, `CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=true`)으로 `dl-stack-true`를 다시 실행했다. 워커 PID는 764다. 13:34:52.666에 `WAITING ... (Status: BLOCKED)` 두 줄이 찍힌 뒤 로그가 멈췄고, 관찰이 끝나는 13:37:45까지 새 줄은 없었다. 로그가 멈춰 있는 동안 VM의 root 계정으로 스택을 떴다. 원본은 [`evidence/dl-stack-true/stack/`](../evidence/dl-stack-true/stack/)에 있다.

```text
[ py-spy dump --pid 764 (13:35:57), Python 쪽 스택의 맨 위 ]
MainThread       _wait_for_tstate_lock ← join (threading.py:1096) ← trigger_deadlock (os_pbl.py:725)
Worker-Thread-1  thread_1_logic (os_pbl.py:693)
Worker-Thread-2  thread_2_logic (os_pbl.py:712)

[ gdb -p 764 -batch -ex 'thread apply all bt' (13:35:14), 스레드별 대기 지점 ]
Thread 0x7fa1f5691080 (LWP 764, MainThread)       PyThread_acquire_lock_timed → sem_wait → futex_word=0x7fa1ec000b70
Thread 0x7fa1f3daa6c0 (LWP 843, Worker-Thread-1)  PyThread_acquire_lock_timed → sem_wait → futex_word=0x3212c220
Thread 0x7fa1f35a96c0 (LWP 844, Worker-Thread-2)  PyThread_acquire_lock_timed → sem_wait → futex_word=0x32134ff0
```

- gdb와 py-spy는 스레드를 같은 주소로 보여 준다. `0x7fa1f3daa6c0`이 LWP 843이면서 Worker-Thread-1이고, `0x7fa1f35a96c0`이 LWP 844이면서 Worker-Thread-2다. 로그로는 알 수 없던 이름과 TID가 이렇게 이어진다.
- 두 워커 모두 Python 락을 얻으려다 시간 제한 없이(`abstime=0x0`) 멈춰 있고, 기다리는 락 주소가 서로 다르다. 로그에 적힌 대로 Thread-1은 `Socket_Pool_B`, Thread-2는 `Shared_Memory_A`를 기다리는 중이다.
- 메인 스레드는 Worker-Thread-1의 `join()`(스레드가 끝나기를 기다림)에 묶여 있다. 워커가 끝나지 않으니 메인도 넘어가지 못한다.
- 커널 쪽에서도 세 스레드 모두 `wchan`이 `futex_wait`이고, `syscall`이 202번(x86_64의 `futex`)이다. 이 호출의 첫 인자가 gdb에 나온 `futex_word`와 같은 주소다.
- gdb를 붙이기 전(13:35:14.876)과 뗀 뒤(13:35:15.177)의 `ps -L`에서 세 스레드의 상태와 누적 CPU 시간이 그대로였다.

Python 락은 누가 쥐고 있는지 기록하지 않는다. 그래서 어느 스레드가 어느 락을 쥐었는지는 여전히 로그의 `LOCK ACQUIRED` 기록으로 판단했고, 스택으로 확인한 건 두 워커가 서로 다른 락을 기한 없이 기다린다는 데까지다. 커널 스택(`/proc/<pid>/task/<tid>/stack`)은 OrbStack 커널에서 root로도 읽기가 거부돼 `wchan`과 `syscall`로 대신했다.

다시 캡처할 때는 교착이 시작된 뒤 재시작 전에 다음을 실행한다. gdb와 py-spy는 실습 머신에 따로 설치한다. Ubuntu 기본 설정(`ptrace_scope=1`)에서는 일반 계정이 직접 띄우지 않은 프로세스에 붙을 수 없으므로 root로 실행한다.

```bash
pid=<워커 PID>   # 실행 폴더 pids.txt의 worker
sudo ps -L -o pid,tid,stat,wchan:24,time,comm -p "$pid"
for t in /proc/$pid/task/*; do echo "== ${t##*/} $(sudo cat "$t/wchan") / $(sudo cat "$t/syscall")"; sudo cat "$t/stack"; done
sudo gdb -p "$pid" -batch -ex 'info threads' -ex 'thread apply all bt'
sudo py-spy dump --pid "$pid" --locals
```

### 교착상태 4대 조건 대조

| 조건 | 이 사건에서의 근거 |
| --- | --- |
| 상호 배제 | 각 자원은 한 스레드만 쥘 수 있다(`LOCK ACQUIRED ... (Holding...)`, `Strict resource locking is enabled`). |
| 점유 대기 | 각 스레드가 자기 락을 놓지 않은 채 다른 락을 요청했다(`Need resource ...` 다음 `WAITING ...`). |
| 비선점 | 대기 중에 락을 빼앗기거나 시간 초과로 놓는 기록이 없고, 관찰 종료까지 상태가 변하지 않았다. |
| 순환 대기 | Thread-1 → Thread-2 → Thread-1 (위 표). 재실행 스택에서도 두 워커가 서로 다른 락에서 멈춰 있었다. |

네 조건이 모두 성립하고, 관찰 구간에서 두 워커 스레드는 서로의 락을 기다린 채 진행하지 못했다. 교착상태(Deadlock)다. 식사하는 철학자 문제에서 두 철학자가 각자 왼쪽 포크를 들고 오른쪽 포크를 기다리는 상황과 같은 구조다.
다른 가능성은 근거가 맞지 않아 제외했다.

- 정상 유휴 상태: 같은 조건에서 `false`로 바꾸면 로그가 계속 쓰인다(4절).
- 긴 I/O 대기: 대기 위치가 네트워크·디스크(`do_select` 등)가 아니라 `futex_wait`다.
- 단순 락 경합: 한쪽이 락을 놓고 다른 쪽이 작업을 이어 갔다면 진행 로그가 다시 나와야 한다. 마지막 로그 뒤 약 173초 동안 새 기록은 없었다. 재실행 스택에서 두 워커가 기다리던 락 주소도 서로 달랐다.

## 4. Workaround & Verification (조치 및 검증)

`MULTI_THREAD_ENABLE`을 `true` → `false`로 바꿔 동시 실행을 끄고 같은 시간 동안 관찰했다.

| 구분 | 실행 ID / 워커 PID | MULTI_THREAD_ENABLE | 관찰 시작 → 끝 (KST) | 스레드 상태 | 로그 진행 | 결과 |
| --- | --- | --- | --- | --- | --- | --- |
| Before | `dl-before-true` / 9078 | true | 14:50:46 → 14:53:48 | 3개 모두 `futex_wait`, CPU 시간 증가 0 | 15줄, 14:50:55 이후 0줄 | **Deadlock 재현** |
| After | `dl-after-false` / 10758 | false | 14:53:48 → 14:56:50 | 작업 스레드가 `do_select`(일정 간격 대기)로 깨어났다 잠들기를 반복 | 147줄, 마지막 14:56:45 | **회피**, 스케줄러 작업 3개 모두 `Task Completed`, `WAITING/BLOCKED/LOCK` 0건 |

- After 로그는 `Scenario Selected: [Healthy System Monitoring]`(app.log.txt 31행) → `All tasks completed.`(53행)로 이어졌다. 이후에도 MemoryWorker·CpuWorker 기록이 관찰 끝까지 계속 쌓였다. 워커 RSS도 18MB → 268MB로 움직였다(`dl-after-false/logs/monitor.log`).
`false` 설정은 교착이 생기는 동시 실행 경로 자체를 사용하지 않게 한 회피 조치다. 근본 원인인 락 획득 순서 문제는 해결하지 않았으며, 동시 실행 기능을 켜지 못한 상태로 운영해야 한다.

근본 해결을 위한 제안(이번 관찰에서는 적용하거나 검증하지 않았다):
1. 락 획득 순서 통일: 모든 스레드가 `Shared_Memory_A` → `Socket_Pool_B` 순서로만 락을 잡으면 순환 대기를 막을 수 있다.
2. 시간 제한 획득: `lock.acquire(timeout=…)`이 실패하면 이미 잡은 락을 풀고 잠시 뒤 다시 시도한다. 이렇게 점유 대기를 깰 수 있다.
3. 임계 구역 축소: 락을 쥔 채 다른 자원을 요청하지 않도록 작업을 나누고, `with` 문으로 예외가 나도 락이 해제되게 한다.
4. 관제 보강: PID 존재만 보지 말고 "마지막 로그 시각"과 스레드 CPU 시간 증가를 함께 감시한다. 정상 주기(약 3초)의 수십 배 동안 둘 다 멈추면 경보를 낸다.
