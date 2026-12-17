# B4-2 | 장애 진단 — OOM·CPU 과점유·교착상태

격리된 Linux에서 `agent-leak-app`을 실행해 OOM(메모리 부족으로 인한 종료), CPU 과점유, 교착상태(스레드끼리 서로를 기다리며 멈춤)를 재현했다. 메모리와 CPU 실험에서는 앱이 종료됐지만, 교착 실험에서는 프로세스가 살아 있는데도 작업이 멈췄다. 세 경우를 어떻게 구분했는지 관제 기록과 앱 로그를 대조했다.

아래 표에서 각 보고서로 바로 갈 수 있다. [재현 방법](#재현-방법)은 2026-12-16 Ubuntu 24.04.5 LTS(x86_64) 실험을 기준으로 적었다. 당시 수집한 [로그](evidence/)와 새로 실행한 결과는 별도로 보관한다.

## 결과 요약

| 보고서 | 바꾼 변수 | Before | After |
| --- | --- | --- | --- |
| [OOM Crash](reports/oom-crash.md) | `MEMORY_LIMIT` | MemoryGuard(앱 안의 메모리 보호 기능) 종료 기록. 256MB에서 32.7초, 128MB에서 17.3초 | 512MB에서는 힙(앱이 데이터를 쌓는 메모리 영역)이 525MB까지 늘었다가 정리됐다. 관찰 중 보호 종료 없음 |
| [CPU Latency](reports/cpu-latency.md) | `CPU_MAX_OCCUPY` | 80%에서 앱 부하 50.55% 기록 직후 Watchdog(앱 안의 감시 기능)의 SIGTERM(종료 요청 신호), 36.5초 | 40%에서 앱 부하가 상한에 닿을 때마다 내려갔다. 관찰 중 보호 종료 없음 |
| [Deadlock](reports/deadlock.md) | `MULTI_THREAD_ENABLE` | true에서 두 스레드가 서로의 락(한 번에 한 스레드만 쓰도록 거는 잠금)을 기다린 뒤 기록이 끝날 때까지 약 173초간 새 로그 없음 | false에서 작업 3개 완료, 이후에도 로그가 계속 쌓임 |

[스케줄링 추론](reports/scheduling.md)에서는 정상 실행 4건을 비교했다. 등록 순서는 A·B·C였지만 작업 로그는 매번 B → C → A 순으로 겹치지 않고 찍혔다. 우선순위 방식으로 설명할 수 있는 패턴이지만, 이 순서만으로 알고리즘을 확정할 수는 없다.

## 주요 파일과 폴더

- [`reports/`](reports/): 장애 보고서 3건과 스케줄링 추론 보고서.
- [`.github/ISSUE_TEMPLATE/incident-report.md`](.github/ISSUE_TEMPLATE/incident-report.md): 원문 제출물 2번인 이슈 리포트 마크다운 템플릿. 보고서 3건은 이 템플릿의 4개 절(현상, 증거, 원인, 조치·검증)을 따른다. 이 저장소에서 새 이슈를 열면 같은 양식이 채워진다.
- [`evidence/`](evidence/): 실행 ID별 원본 자료. 각 폴더에 실행 조건(`conditions.txt`), 시작·끝 시각, 종료 코드(`result.txt`), 런처(앱을 띄우는 부모 프로세스)·워커(실제 일을 하는 자식 프로세스) PID(`pids.txt`)가 있다. 또 앱 화면 출력(`app.log.txt`), 앱 로그(`logs/agent_app.log`), 관제 로그(`logs/monitor.log`), `ps`·`top`·스레드 표본(`ps.log`·`top.log`·`threads.log`)이 있다. `explore/`는 설정별 동작을 처음 확인한 탐색 실행이다. `dl-stack-true/`는 2026-12-17 교착을 다시 재현해 스레드 스택(`stack/`)을 남긴 실행이다.
- [`bin/`](bin/): 실습에 쓴 스크립트. 앱이나 바이너리를 수정하지 않는다.
  - `monitor.sh`: 표본 한 줄을 남긴다. 15034에서 연결을 기다리는(LISTEN) 워커 PID를 골라 워커 CPU·RSS(실제로 차지한 메모리)·스레드 수와 시스템 CPU·MEM·DISK를 기록한다.
  - `collect.sh`: 워커가 살아 있는 동안 `monitor.sh`, `ps`, `top`, `ps -L`을 차례로 실행한다. 각 묶음의 시작 시각과 `top` 화면 시각은 다를 수 있다.
  - `run.sh`: 환경변수 3개를 인자로 받아 한 번 실행하고 시작·종료 시각, 종료 코드, 실행기 경과 시간을 남긴다.
  - `batch.sh`: 보고서용 정식 실행 7건을 순서대로 돌린다. 교착 실행 중에는 `ps -ef`, `pstree`, `top -H`, `/proc/<pid>/status` 추가 캡처도 남긴다.
- [`attachments/`](attachments/): 코디세이 제공 앱 ZIP(원본 그대로).
- [`docs/incident-verification.md`](docs/incident-verification.md): 실행별 근거와 비교 기준.

## 실습 환경

| 항목 | 값 |
| --- | --- |
| 실습 머신 | macOS 호스트의 OrbStack 격리 머신. Mac 폴더 공유 끔, CPU 2개·메모리 4GiB 제한(리눅스 자원 제한 기능인 cgroup) |
| OS | Ubuntu 24.04.5 LTS, x86_64, procps-ng 4.0.4 |
| 실행 계정 | 일반 사용자 `agent`(uid 1000, sudo 권한 없음) |
| 앱 | ZIP 안의 `agent-leak-app-x86`. 버전 표기가 없어 파일 지문인 SHA-256 `7e0a19cf…3bb3e40`으로 식별 |
| 포트 노출 | 앱은 `0.0.0.0:15034`에 바인딩한다(모든 네트워크 주소에서 접속을 받는다). 호스트 쪽 전달은 `127.0.0.1:15034`로만 열리게 OrbStack의 LAN 노출을 끄고 확인했다 |
| 디렉터리 | `AGENT_HOME=~/agent_home`, `upload_files/`·`api_keys/secret.key` 준비. 각 실행 폴더의 `logs/`를 `AGENT_LOG_DIR`로 사용 |

`secret.key` 내용과 전체 환경변수는 증거에 남기지 않았다.

## 재현 방법

격리된 Ubuntu에서 일반 사용자로 진행한다. 실행 전에 15034 포트가 외부에 노출되지 않는지 확인한다. Bash, Python 3, `timeout`, `unzip`, `procps`(`ps`, `top`, `pgrep`), `psmisc`(`pstree`), `util-linux`(`script`), `iproute2`(`ss`)가 필요하다.

아래 명령은 저장소 루트에서 실행한다. 키 문자열은 원문 4.1의 값으로 바꾼다. ARM64에서는 압축을 풀 때와 설치할 때 모두 `agent-leak-app-arm64`를 쓴다.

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
~/run.sh oom-before-256 256 40 false 120 2 && cat ~/runs/oom-before-256/result.txt

# 보고서용 7건을 한 번에 돌리려면 (약 20분)
~/batch.sh
```

- **단건:** `~/runs/<실행ID>/`가 이미 있으면 기존 기록을 그대로 두고 중단한다. 다시 실행할 때는 `oom-before-256-2`처럼 새 ID를 쓴다.
- **일괄:** `batch.sh`는 매번 `~/runs/batch.XXXXXXXX/` 아래에 7건을 저장한다. `XXXXXXXX`는 자동으로 정해지며 시작할 때 실제 경로가 출력된다. 첫 결과는 그 안의 `oom-before-256/result.txt`에, 일괄 실행이 끝난 시각은 `BATCH_DONE`에 남는다. 단건 결과와 이전 일괄 결과는 바뀌지 않는다.

새로 실행하면 앱 화면 출력은 실행 폴더의 `app.out`에 남는다. 보고서에서 인용한 `app.log.txt`에 해당하는 파일이다. 같은 이름의 사본이 필요하면 해당 실행 폴더에서 `cp -n app.out app.log.txt`로 복사한다. `logs/agent_app.log`는 앱이 따로 쓴 로그다.

## 설정이 시나리오를 고른다

부팅 직후 `Resource Check` 화면이 세 설정을 권장 범위와 비교한다. 이번 실측에서 관찰한 조합은 다음과 같다.

| MEMORY_LIMIT | CPU_MAX_OCCUPY | MULTI_THREAD_ENABLE | 나타난 동작 |
| --- | --- | --- | --- |
| 128·256 (WARNING) | 40 (OK) | false | MemoryWorker 누수 → MemoryGuard 자가 종료 |
| 512 (OK) | 80·100 (WARNING) | false | 앱 부하가 50%를 넘은 첫 표본 직후 Watchdog 종료 기록 |
| 512 (OK) | 40 (OK) | true (WARNING) | 두 워커 스레드 교착 |
| 512 (OK) | 40 (OK) | false (OK) | `Healthy System Monitoring` — 스케줄러 작업, 메모리 정리(cleanup), CPU cooldown 반복 |

## 관찰 순서

**시각 맞추기 → 대상 식별 → 생존과 진행 구분 → 로그 대조 → 원인 판정**

1. **기준점.** 실행 ID, 시작 시각(시간대 포함), 설정값을 먼저 적는다(`run.sh`가 `conditions.txt`·`start.txt`로 남긴다).
2. **PID.** 같은 이름의 프로세스가 둘 뜬다. 부모(런처, RSS 약 2MB)와 자식(워커, `nice=10`은 실행 우선순위를 낮춘 값, 15034 LISTEN)이다. 메모리·CPU·스레드는 워커에서 봐야 한다. 이름으로만 고르면(`pgrep -f`) 런처를 잡을 수 있다.
3. **분기.** PID가 사라졌으면 종료 직전 로그를 본다. 종료 코드 137은 9번 신호(SIGKILL, 강제 종료), 143은 15번 신호(SIGTERM)로 끝났다는 뜻이다(128+신호 번호). 이번 실험에서 137은 MemoryGuard의 자가 종료 기록과, 143은 Watchdog의 SIGTERM 기록과 맞았다. 종료 코드만으로 누가 신호를 보냈는지는 알 수 없다. PID가 살아 있으면 로그 수정 시각과 스레드 CPU 시간(`TIME+`)이 변하는지 본다.
4. **판정 보류.** 관제 오류·권한 부족·짧은 표본은 빈 구간을 만든다. 누락을 사용량 0이나 종료로 바꾸지 않는다. `cpu-before-80`의 앱 부하는 50.55%까지 올랐지만, 워커 CPU의 1초 관제 표본은 최대 5.0%였다. [CPU 보고서](reports/cpu-latency.md)에서 본실험과 탐색 실행의 측정 시점과 간격을 구분했다.

### 어떤 도구로 무엇을 볼까

| 자료 | 읽는 법 | 한계 |
| --- | --- | --- |
| `ps -p <PID> -o pid,ppid,stat,etime,pcpu,pmem,rss,nlwp,ni,comm` | 상태·경과 시간·CPU·메모리·스레드 수를 시각별로 기록한다. | `pcpu`는 실행 이후 평균이라 짧은 급등을 희석한다. |
| `top -b -n 1 -p <PID>`, `top -H -b -n 2 -d 5 -p <PID>` | `-b` 텍스트, `-p` 대상 PID, `-H` 스레드별. 두 화면 사이 `TIME+` 변화로 실제 CPU 사용을 본다. | 첫 화면의 %CPU는 짧은 구간이라 흔들린다. |
| `ps -L -p <PID> -o pid,lwp,stat,pcpu,time,wchan:20` | 스레드별 상태와 커널 대기 위치. `futex_wait`는 락 대기, `do_select`는 시간·입출력 대기다. | 대기 위치만으로 락 보유자를 특정하지 않는다. 보유 관계는 앱 로그로 확인한다. |
| `/proc/<PID>/status` | `VmRSS`, `Threads`와 메인 스레드의 자발적 문맥 전환 횟수(`voluntary_ctxt_switches`)를 비교한다. | 이 횟수만으로 다른 스레드의 실행 여부를 알 수 없다. |

### monitor.sh 측정 방식

- **대상:** `ss -H -ltnp "sport = :15034"`에서 포트를 쥔 PID(워커)를 고른다. 포트를 찾지 못하면 `pgrep -n -x agent-leak-app`(가장 최근 프로세스)으로 대신한다.
- **CPU:** 1초(`MONITOR_SAMPLE_SECONDS`) 동안 `/proc/stat`의 `cpu` 행이 얼마나 변했는지로 `SYS_CPU`를 구한다(iowait는 유휴에 포함). 실습 머신에 설정한 CPU 2개 제한을 분모로 쓰지 않는다. `PROC_CPU`는 같은 구간 `/proc/<pid>/stat`의 `utime+stime` 변화로 구한다(1코어=100%).
- **메모리:** 시스템은 `/proc/meminfo`의 `100 × (MemTotal − MemAvailable) / MemTotal`, 워커는 `/proc/<pid>/status`의 `VmRSS`다. 이 머신의 MemTotal은 VM 전체(16,064MiB)라 시스템 MEM 비율은 워커 메모리 변화를 잘 보여 주지 못한다. 그래서 워커 RSS를 같이 남긴다.
- **실행:** 한 번 실행하면 표본 한 줄을 남기고 끝난다. 반복 수집은 `collect.sh`가 워커가 살아 있는 동안 `monitor.sh` → `ps` → `top` → `ps -L`을 한 묶음으로 돌리고, `run.sh`의 표본 간격(예: 2초)만큼 쉰 뒤 다시 돈다.

  ```bash
  # 앱이 떠 있는 상태에서 한 줄 추가. 대상 포트·이름·CPU 측정 구간은 환경변수로 바꾼다
  mkdir -p ~/runs/manual/logs
  AGENT_LOG_DIR=~/runs/manual/logs AGENT_PORT=15034 MONITOR_PROCESS=agent-leak-app \
    MONITOR_SAMPLE_SECONDS=1 ~/agent_home/bin/monitor.sh
  tail -n 1 ~/runs/manual/logs/monitor.log
  # 출력 예(oom-before-256 실측): [2026-12-16 14:39:12] PID:3825 STATE:S PROC_CPU:0.0% RSS:43MB THREADS:1 SYS_CPU:0.3% SYS_MEM:4.1% DISK_USED:1%
  ```

  `STATE`는 프로세스 상태(`S` 잠듦, `R` 실행 중), `PROC_CPU`는 워커의 CPU(1코어=100%), `RSS`는 워커 메모리, `THREADS`는 스레드 수, `SYS_*`·`DISK_USED`는 시스템 전체 값이다.
- **기록:** `$AGENT_LOG_DIR/monitor.log`에 `[시각] PID:<워커> STATE:<상태> PROC_CPU:<%> RSS:<MB> THREADS:<수> SYS_CPU:<%> SYS_MEM:<%> DISK_USED:<%>` 한 줄씩 쓴다. 오류는 표준 오류로 보낸다.
- **개선 후보:** 워커 RSS 증가율 경보, 앱 마지막 로그 시각과 스레드 CPU 시간의 동시 정체 감지(교착), 앱 지표와 OS 지표의 차이 기록.
- **표본 간격 늘리기 계획:** 평소에는 지금처럼 묶음 사이를 1~3초 쉬며 모으고, 이상 징후가 보이면 그 구간만 촘촘하게 모은다. 한 묶음을 도는 데 약 1초가 더 들어서 실제 간격은 2~4초였다.

  | 징후 | 바꿀 간격 | 이유 |
  | --- | --- | --- |
  | 워커 RSS가 표본 3개 연속 증가 | 쉬는 시간 3초 → 0초. 묶음을 쉬지 않고 이어 돌리면 약 1초마다 한 줄이 쌓인다 | OOM 종료 직전 몇 초의 상승 곡선을 놓치지 않으려고 |
  | 앱 부하 로그가 40%를 넘음 | `MONITOR_SAMPLE_SECONDS`를 1초 → 0.2초로 줄이고 `top -H`를 함께 | 이번처럼 1초 평균이 짧은 급등(앱 부하 50.55%)을 희석하지 않게 |
  | 앱 로그가 평소 간격의 3배 넘게 끊김 | 즉시 `top -H`·`ps -L`·`/proc/<pid>/status`를 1초 간격으로 5회, 이어서 스레드 스택(gdb·py-spy) 1회 | 교착이 시작된 시점과 스레드 상태를 재시작 전에 남기려고 |

  간격을 줄이면 관제 자체의 CPU와 로그 크기가 늘어나므로, 징후가 사라지면 원래 간격으로 되돌린다. 이 계획은 아직 스크립트에 구현하지 않았다.

## 운영 판단

### 치명도 판단

세 장애 중 교착을 가장 위험하게 봤다. 메모리와 CPU 실험에서는 프로세스가 사라졌지만 교착 때는 PID가 남아 생존 여부만 확인하는 관제를 통과하기 때문이다. 어느 경우든 재시작만으로 재발을 막을 수 있는지는 확인하지 않았다.

| 장애 | 관찰한 현상 | 먼저 볼 기록 | 다른 작업에 미칠 수 있는 영향 |
| --- | --- | --- | --- |
| 교착 | PID는 남고 작업은 멈춤 | 마지막 락 대기 로그와 스레드 상태 | 같은 자원을 기다리는 작업도 멈출 수 있음 |
| 메모리 누수 | 워커 메모리 증가 후 종료 | RSS 추이와 MemoryGuard 로그 | 메모리가 고갈되면 다른 프로세스에도 영향 |
| CPU 부하 | Watchdog 로그 직후 종료 | 앱 부하와 워커 CPU를 따로 확인 | 같은 코어를 쓰는 작업이 늦어질 수 있음. 이번에는 지연을 측정하지 않음 |

### 동시에 터졌을 때 우선순위

1. 메모리가 고갈되거나 다른 작업까지 느려지면 증거를 더 모으려고 중단을 미루지 않는다. 먼저 피해가 번지는 작업을 제한하거나 멈춘다.
2. 여유가 있으면 재시작 전에 `ps`와 `top -H` 출력, 앱·관제 로그를 보존한다. 교착은 재시작하면 어느 스레드가 무엇을 기다렸는지 확인하기 어렵다.
3. 설정을 바꾼 뒤에는 프로세스가 살아 있는지뿐 아니라 작업이 끝나는지도 확인한다. 락 획득 순서, 메모리 정리 시점, CPU 할당량은 별도로 검토한다.

## 회고

놓칠 뻔한 것은 두 가지였다. 같은 이름의 프로세스가 둘이라 이름으로 고르면 런처(RSS 2MB)를 보게 된다. 그래서 포트를 쥔 PID를 고르도록 `monitor.sh`를 바꿨다. 또 시스템 MEM 비율은 VM 전체 기준이라 256MB 누수가 1.7%p로만 보였다. 워커 RSS를 같이 기록해 해결했다.

탐색 실행 `probe3`에서 워커 CPU가 `top`에 한 번 30%로 찍혔다. 같은 실행의 1초 관제 표본은 최대 4%였다. 순간 표본만으로 CPU 과점유가 이어졌다고 볼 수는 없다. 설정값이 80과 100일 때 모두 앱 부하가 50%를 처음 넘긴 직후 종료돼, 설정한 상한과 보호 임계치가 별개라고 추론했다.

절차에서 고친 점도 있다. 첫 시험 실행에서는 종료 직전 메시지(`SELF-TERMINATED`)가 버퍼에 묶여 빠졌다. 그 뒤로 화면 출력은 가상 터미널(`script`)로 받았다. 실행 조건·시각·종료 코드는 `run.sh`가 자동으로 남기게 해서, 전후 비교 표를 원본 파일에서 바로 채울 수 있었다.

`batch.sh`는 교착 실험에서 정해진 시각에 스레드 상태를 수집한다. 다음에는 평소보다 오래 로그가 끊길 때도 `top -H`와 `/proc/<pid>/status`를 남기면 정지가 시작된 시점을 좁힐 수 있다.

## 전후 비교와 보고

앱 설정은 한 번에 하나씩 바꿨지만 관찰 제한과 수집 간격은 달랐다. `conditions.txt`의 `sample`은 한 묶음을 수집한 뒤 쉬는 시간이다. 실제 기록 간격에는 1초간의 CPU 측정과 명령 실행 시간도 들어간다.

| 실험 | 관찰 제한(변경 전 → 후) | 수집 후 대기(변경 전 → 후) |
| --- | --- | --- |
| 메모리 | 120초 → 300초 | 2초 → 3초 |
| CPU | 120초 → 300초 | 1초 → 3초 |
| 교착 | 180초 → 180초 | 2초 → 2초 |

수집 간격이 길면 짧은 변화는 놓칠 수 있다. `result.txt`의 `exit=124`는 관찰 제한에 걸렸다는 뜻이다. 실행기가 종료를 마칠 때까지 걸린 302초를 앱의 생존 시간으로 쓰지 않았다. [실행별 근거와 비교 기준](docs/incident-verification.md)에서 원본을 확인할 수 있다.
