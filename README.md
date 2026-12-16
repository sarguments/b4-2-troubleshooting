# B4-2 | 장애 진단 — OOM·CPU 과점유·교착상태

제공 앱 `agent-leak-app`을 격리된 Linux에서 실행해 장애 3종을 재현했다. 관제 데이터와 로그로 원인을 추론하고, 설정 변경 전후를 비교해 GitHub Issue 형식 보고서로 남겼다.

**시작점:** 보고서는 [`reports/`](reports/)의 [OOM](reports/oom-crash.md), [CPU](reports/cpu-latency.md), [교착](reports/deadlock.md) 순서로 읽는다. 직접 재현하려면 [재현 방법](#재현-방법)을 따른다.

**검증 상태:** 2026-12-16 Ubuntu 24.04.5 LTS(x86_64)에서 장애 3종을 실측했다. 보고서 3건과 보너스 1건은 이때 모은 [`evidence/`](evidence/) 원본 로그를 근거로 작성했다.

## 결과 요약

| 보고서 | 바꾼 변수 | Before | After |
| --- | --- | --- | --- |
| [OOM Crash](reports/oom-crash.md) | `MEMORY_LIMIT` | 256MB → 32.7초 만에 MemoryGuard 자가 종료(SIGKILL), 128MB → 17.3초 | 512MB → 302초 이상 생존(관찰 종료) |
| [CPU Latency](reports/cpu-latency.md) | `CPU_MAX_OCCUPY` | 80% → 부하 50.55%에서 Watchdog SIGTERM, 36.5초 | 40% → 40%에서 cooldown 반복, 302초 이상 생존 |
| [Deadlock](reports/deadlock.md) | `MULTI_THREAD_ENABLE` | true → 두 스레드가 서로의 락을 기다리며 173초간 로그 0줄 | false → 작업 3개 완료, 로그 계속 진행 |
| [스케줄링 추론(보너스)](reports/scheduling.md) | — | 4개 실행 모두 등록 A·B·C, 실행 B → C → A, 끼어듦 없음 | 비선점형 Priority로 추론 |

## 주요 파일과 폴더

- [`reports/`](reports/): 장애 보고서 3건과 스케줄링 추론 보고서.
- [`evidence/`](evidence/): 실행 ID별 원본 자료. 각 폴더에 실행 조건(`conditions.txt`), 시작·끝 시각, 종료 코드(`result.txt`), 런처·워커 PID(`pids.txt`)가 있다. 또 앱 화면 출력(`app.log.txt`), 앱 로그(`logs/agent_app.log`), 관제 로그(`logs/monitor.log`), `ps`·`top`·스레드 표본(`ps.log`·`top.log`·`threads.log`)이 있다. `explore/`는 설정별 동작을 처음 확인한 탐색 실행이다.
- [`bin/`](bin/): 실습에 쓴 스크립트. 앱이나 바이너리를 수정하지 않는다.
  - `monitor.sh`: 표본 한 줄을 남긴다. 15034를 LISTEN 중인 워커 PID를 골라 워커 CPU·RSS·스레드 수와 시스템 CPU·MEM·DISK를 기록한다.
  - `collect.sh`: 앱이 살아 있는 동안 `monitor.sh`, `ps`, `top`, `ps -L`을 같은 시각에 반복 수집한다.
  - `run.sh`: 환경변수 3개를 인자로 받아 한 번 실행하고, 실행 폴더에 시각·종료 코드·생존 시간을 남긴다.
  - `batch.sh`: 보고서용 정식 실행 7건을 순서대로 돌린다. 교착 실행 중에는 `ps -ef`, `pstree`, `top -H`, `/proc/<pid>/status` 추가 캡처도 남긴다.
- [`attachments/`](attachments/): 코디세이 제공 앱 ZIP(원본 그대로).
- [`docs/incident-verification.md`](docs/incident-verification.md): 장애 전후 비교 체크리스트.

## 실습 환경

| 항목 | 값 |
| --- | --- |
| 실습 머신 | macOS 호스트의 OrbStack 격리 머신. Mac 폴더 공유 끔, CPU 2개·메모리 4GiB 제한(cgroup) |
| OS | Ubuntu 24.04.5 LTS, x86_64, procps-ng 4.0.4 |
| 실행 계정 | 일반 사용자 `agent`(uid 1000, sudo 권한 없음) |
| 앱 | ZIP 안의 `agent-leak-app-x86`. 버전 표기가 없어 SHA-256 `7e0a19cf…3bb3e40`으로 식별 |
| 포트 노출 | 앱은 `0.0.0.0:15034`에 바인딩한다. 호스트 쪽 전달은 `127.0.0.1:15034`로만 열리게 OrbStack의 LAN 노출을 끄고 확인했다 |
| 디렉터리 | `AGENT_HOME=~/agent_home`, `upload_files/`·`api_keys/secret.key` 준비. 실행마다 `AGENT_LOG_DIR=~/runs/<실행ID>/logs` |

`secret.key` 내용과 전체 환경변수는 증거에 남기지 않았다.

## 재현 방법

격리된 Linux에서 root가 아닌 일반 사용자로 진행한다. `unzip`, `psmisc`(`pstree`), `util-linux`(`script`), `iproute2`(`ss`)가 필요하다. 아래는 저장소 루트에서 실행하는 기준이며, 파일 배치는 실측 때와 같다.

```bash
# 1. 실행 조건 준비 (원문 4.1)
mkdir -p ~/agent_home/{bin,upload_files,api_keys} ~/runs
unzip -o attachments/agent-app-leak.zip agent-leak-app-x86 -d /tmp/b4-2   # arm64 머신이면 agent-leak-app-arm64
install -m 755 /tmp/b4-2/agent-leak-app-x86 ~/agent_home/bin/agent-leak-app
printf '%s' '<원문 4.1에 지정된 키 문자열>' > ~/agent_home/api_keys/secret.key
chmod 600 ~/agent_home/api_keys/secret.key

# 2. 스크립트 배치: 관제·수집은 ~/agent_home/bin/, 실행기는 홈에 둔다
install -m 755 bin/monitor.sh bin/collect.sh ~/agent_home/bin/
install -m 755 bin/run.sh bin/batch.sh ~/

# 3. 한 번 실행: <실행ID> <MEMORY_LIMIT> <CPU_MAX_OCCUPY> <MULTI_THREAD_ENABLE> [최대초] [표본간격]
~/run.sh oom-before-256 256 40 false 120 2
cat ~/runs/oom-before-256/result.txt   # 실측 때 exit=137 elapsed=32.7

# 보고서용 7건을 한 번에 돌리려면 (약 20분)
~/batch.sh
```

포트 15034가 외부 네트워크에 열리지 않는지 실행 전에 확인한다. 실측 때는 앱이 `0.0.0.0:15034`에 바인딩해도 호스트에서는 `127.0.0.1:15034`로만 열렸다.

## 설정이 시나리오를 고른다

부팅 직후 `Resource Check` 화면이 세 설정을 권장 범위와 비교한다. 이번 실측에서 관찰한 조합은 다음과 같다.

| MEMORY_LIMIT | CPU_MAX_OCCUPY | MULTI_THREAD_ENABLE | 나타난 동작 |
| --- | --- | --- | --- |
| 128·256 (WARNING) | 40 (OK) | false | MemoryWorker 누수 → MemoryGuard 자가 종료 |
| 512 (OK) | 80·100 (WARNING) | false | CpuWorker 부하 상승 → 50% 초과 시 Watchdog 종료 |
| 512 (OK) | 40 (OK) | true (WARNING) | 두 워커 스레드 교착 |
| 512 (OK) | 40 (OK) | false (OK) | `Healthy System Monitoring` — 스케줄러 작업, 메모리 정리(cleanup), CPU cooldown 반복 |

## 관찰 순서

**시각 맞추기 → 대상 식별 → 생존과 진행 구분 → 로그 대조 → 원인 판정**

1. **기준점.** 실행 ID, 시작 시각(시간대 포함), 설정값을 먼저 적는다(`run.sh`가 `conditions.txt`·`start.txt`로 남긴다).
2. **PID.** 같은 이름의 프로세스가 둘 뜬다. 부모(런처, RSS 약 2MB)와 자식(워커, `nice=10`, 15034 LISTEN)이다. 메모리·CPU·스레드는 워커에서 봐야 한다. 이름으로만 고르면(`pgrep -f`) 런처를 잡을 수 있다.
3. **분기.** PID가 사라졌으면 마지막 표본과 종료 직전 로그를 대조한다. 종료 코드 137은 SIGKILL(MemoryGuard), 143은 SIGTERM(Watchdog)이다. PID가 살아 있으면 로그 수정 시각, 스레드 CPU 시간(`TIME+`), 문맥 전환 횟수가 멈췄는지 본다.
4. **판정 보류.** 관제 오류·권한 부족·짧은 표본은 빈 구간을 만든다. 누락을 사용량 0이나 종료로 바꾸지 않는다. 앱 지표와 OS 측정이 다르면 둘 다 남긴다. CPU 실행에서는 앱의 `Current Load`가 50%를 넘을 때도 OS 실측 워커 CPU가 5% 이하였다.

### 어떤 도구로 무엇을 볼까

| 자료 | 읽는 법 | 한계 |
| --- | --- | --- |
| `ps -p <PID> -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm` | 상태·경과 시간·CPU·메모리·스레드 수를 시각별로 기록한다. | `pcpu`는 실행 이후 평균이라 짧은 급등을 희석한다. |
| `top -b -n 1 -p <PID>`, `top -H -b -n 2 -d 5 -p <PID>` | `-b` 텍스트, `-p` 대상 PID, `-H` 스레드별. 두 화면 사이 `TIME+` 변화로 실제 CPU 사용을 본다. | 첫 화면의 %CPU는 짧은 구간이라 흔들린다. |
| `ps -L -p <PID> -o pid,lwp,stat,pcpu,time,wchan:20` | 스레드별 상태와 커널 대기 위치. `futex_wait`는 락 대기, `do_select`는 시간·입출력 대기다. | 대기 위치만으로 락 보유자를 특정하지 않는다. 보유 관계는 앱 로그로 확인한다. |
| `/proc/<PID>/status` | `VmRSS`, `Threads`, `voluntary_ctxt_switches`. 문맥 전환 수가 그대로면 그사이 한 번도 깨어나지 않았다는 뜻이다. | 한 시점 값이므로 두 번 이상 비교한다. |

### monitor.sh 측정 방식

- **대상:** `ss -H -ltnp "sport = :15034"`에서 포트를 쥔 PID(워커)를 고른다. 포트를 찾지 못하면 `pgrep -n -x agent-leak-app`(가장 최근 프로세스)으로 대신한다.
- **CPU:** 1초(`MONITOR_SAMPLE_SECONDS`) 동안 `/proc/stat` 전체 CPU 행의 변화로 시스템 사용률을 구한다(B4-1과 같은 식, iowait는 유휴에 포함). 같은 구간 `/proc/<pid>/stat`의 `utime+stime` 변화로 워커 사용률을 구한다(1코어=100%).
- **메모리:** 시스템은 `/proc/meminfo`의 `100 × (MemTotal − MemAvailable) / MemTotal`, 워커는 `/proc/<pid>/status`의 `VmRSS`다. 이 머신의 MemTotal은 VM 전체(16,064MiB)라 시스템 MEM 비율은 워커 메모리 변화를 잘 보여 주지 못한다. 그래서 워커 RSS를 같이 남긴다.
- **기록:** `$AGENT_LOG_DIR/monitor.log`에 `[시각] PID:<워커> STATE:<상태> PROC_CPU:<%> RSS:<MB> THREADS:<수> SYS_CPU:<%> SYS_MEM:<%> DISK_USED:<%>` 한 줄씩 쓴다. 오류는 표준 오류로 보낸다.
- **개선 후보:** 워커 RSS 증가율 경보, 앱 마지막 로그 시각과 스레드 CPU 시간의 동시 정체 감지(교착), 앱 지표와 OS 지표의 차이 기록.

## 운영 판단

### 치명도 판단

기준은 영향 범위(서비스 전체인가), 탐지 난이도(관제가 바로 알아채는가), 자동 복구 가능성(재시작하면 풀리는가), 확산 위험(다른 프로세스까지 번지는가) 네 가지다.

| 장애 | 영향 범위 | 탐지 난이도 | 자동 복구 | 확산 위험 | 판단 |
| --- | --- | --- | --- | --- | --- |
| Deadlock | 서비스 전체 정지 | **어려움** — PID·포트가 살아 있어 생존 확인만 하는 관제에 안 걸림 | 안 됨(영원히 대기) | 낮음 | **가장 치명적** |
| OOM | 서비스 전체 중단 | 쉬움 — 프로세스가 사라짐 | 재시작하면 같은 시간 뒤 재발 | 보호 정책이 없으면 시스템 전체 메모리 고갈로 번짐 | 높음 |
| CPU 과점유 | 서비스 중단 + 같은 코어의 다른 작업 지연 | 보통 | 재시작하면 재발 | 같은 호스트의 다른 프로세스 응답 지연 | 높음 |

**예방:** 교착은 락 순서 통일과 시간 제한 획득으로 막는다. 누수는 컬렉션 상한과 RSS 증가율 경보로, 과점유는 작업 분할과 OS 할당량(`cpu.max`)으로 막는다.

### 동시에 터졌을 때 우선순위

1. **증거부터 보존한다.** 재시작하기 전에 `ps`·`top -H` 한 번과 앱·관제 로그 사본을 남긴다(1분 이내).
2. **번지는 장애부터 막는다.** 메모리 고갈이 진행 중이면 가장 먼저 대응한다. 다른 프로세스와 커널 OOM Killer까지 끌어들이기 때문이다. 다음은 CPU 과점유로, 같은 호스트 전체의 응답을 늦춘다.
3. **조용한 정지를 확인한다.** 교착은 번지지 않지만 스스로 풀리지 않는다. 앞의 두 장애를 막은 뒤 로그 정체 여부로 확인하고, 증거를 남긴 다음 재시작한다.
4. **임시 조치 후 근본 조치를 건다.** 환경변수 조정은 시간을 버는 조치일 뿐이다. 코드 수정 이슈를 따로 연다.

## 회고

- **놓칠 뻔한 것:**
  - 같은 이름의 프로세스가 둘이라 이름으로 고르면 런처(RSS 2MB)를 보게 된다. 그래서 포트를 쥔 PID를 고르도록 `monitor.sh`를 바꿨다.
  - 시스템 MEM 비율은 VM 전체 기준이라 256MB 누수가 1.7%p로만 보였다. 워커 RSS를 같이 기록해 해결했다.
- **예상과 달랐던 것:**
  - CPU 시나리오에서 앱이 보고한 부하는 50%를 넘었지만, OS 실측 CPU는 5% 이하였다. 앱 지표만 믿었다면 "CPU가 실제로 폭주했다"고 잘못 썼을 것이다.
  - 또 `CPU_MAX_OCCUPY=80`인데도 50%에서 종료돼, 설정값과 보호 임계치가 별개임을 알았다.
- **절차 개선:**
  - 화면 출력은 가상 터미널(`script`)로 받아야 종료 직전 메시지(`SELF-TERMINATED`)가 버퍼에 묶여 사라지지 않는다. 첫 시험 실행에서는 이 줄이 빠졌다.
  - 실행 조건·시각·종료 코드를 `run.sh`가 자동으로 남기게 해서, 전후 비교 표를 원본 파일에서 바로 채울 수 있었다.
- **자동화 후보:** `batch.sh`처럼 Before/After를 한 번에 돌리는 실행기에 "로그 정체 N초 이상이면 `top -H`·`/proc/<pid>/status` 자동 캡처"를 붙이면 교착 증거를 사람 없이 확보할 수 있다.

## 전후 비교와 보고

설정은 한 번에 하나만 바꾸고 나머지 조건을 맞춰 다시 측정했다. 관찰을 끝까지 했는데도 살아 있으면 생존 시간을 하한으로 표시했다. 상세 기준은 [전후 비교 체크리스트](docs/incident-verification.md)를 따른다.

기준: B4-2 미션 원문 2·4·5·6·7절.
