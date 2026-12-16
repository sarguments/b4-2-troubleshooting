# [Analysis] 로그 패턴 분석을 통한 스케줄링 알고리즘 추론 (보너스)

## 1. 로그 관찰 개요

세 설정이 모두 권장 범위(`MEMORY_LIMIT=512`, `CPU_MAX_OCCUPY=40`, `MULTI_THREAD_ENABLE=false`)일 때 앱은 `Healthy System Monitoring` 시나리오를 고르고, 시작 직후 Scheduler가 작업 3개(Thread-A·B·C)를 처리한다. 서로 다른 시각의 독립 실행 4건에서 이 구간을 모아 비교했다.

## 2. 증거 자료

```text
[ evidence/dl-after-false/app.log.txt 36~53행 발췌, 날짜·로그 수준 생략 ]
14:53:50,503 [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
14:53:50,504 [Scheduler] Starting task execution...
14:53:50,504 [Thread-B] Task Started. Calculating... (20%)
14:53:50,555 [Thread-B] Calculating... (40%)
14:53:50,607 [Thread-B] Calculating... (60%)
14:53:50,659 [Thread-B] Calculating... (80%)
14:53:50,711 [Thread-B] Task Completed. (100%)
14:53:50,762 [Thread-C] Task Started. Calculating... (20%)
  … (40%·60%·80%)
14:53:50,966 [Thread-C] Task Completed. (100%)
14:53:51,017 [Thread-A] Task Started. Calculating... (20%)
  … (40%·60%·80%)
14:53:51,221 [Thread-A] Task Completed. (100%)
14:53:51,272 [Scheduler] All tasks completed.
```

| 실행 ID | 등록 순서 | 실행 순서 | 작업 하나의 길이 | 다른 작업이 끼어든 횟수 |
| --- | --- | --- | --- | --- |
| `explore/probe4` | A, B, C | B → C → A | 약 0.20초 | 0 |
| `oom-after-512` | A, B, C | B → C → A | 약 0.20초 | 0 |
| `cpu-after-40` | A, B, C | B → C → A | 약 0.20초 | 0 |
| `dl-after-false` | A, B, C | B → C → A | 약 0.20초 | 0 |

## 3. 패턴 분석 및 결론

- **라운드 로빈이 아니다:** 진행률 20% → 100%가 한 작업 안에서 끊김 없이 이어지고, 다음 작업은 앞 작업의 `Task Completed` 뒤에만 시작한다. 시간 할당량마다 작업이 교대하는 모습(A 20% → B 20% → …)이 4건 모두에서 한 번도 없다. 즉 **비선점형**이다.
- **등록 순서대로 처리하는 FCFS와 다르다:** 등록은 A, B, C인데 실행은 매번 B, C, A다. 4번 실행해 순서가 한 번도 바뀌지 않았으므로 우연한 도착 순서라기보다 정해진 기준에 따른 정렬로 보인다.
- **최종 결론:** 작업마다 정해진 우선순위대로 하나씩 끝까지 처리하는 **비선점형 Priority 스케줄링**으로 추론한다. 다만 로그에 우선순위 값이나 실제 도착 시각이 나오지 않는다. 그래서 "등록 목록 순서와 실제 도착 순서가 다른 FCFS" 가능성은 완전히 배제하지 못했다.
- **장단점과 적합한 서비스:**
  - 장점: 중요한 작업을 먼저 끝내고, 작업 전환 비용이 거의 없다.
  - 단점: 낮은 우선순위 작업이 계속 밀리는 기아(starvation) 위험이 있고, 긴 작업 하나가 뒤 작업을 모두 붙잡는다.
  - 적합한 곳: 작업 길이가 짧고 중요도가 분명한 배치·백오피스 처리(예: 정산 → 리포트 → 정리 순)에 맞다.
  - 맞지 않는 곳: 여러 사용자에게 고르게 빠른 응답을 줘야 하는 웹 서버는 라운드 로빈 계열이 더 낫다.
