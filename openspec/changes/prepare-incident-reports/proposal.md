## Why

B4-2에서 같은 무응답처럼 보이는 현상도 앱의 보호 종료와 살아 있는 스레드의 대기로 갈린다. 원문이 요구하는 Linux 실측 자료가 아직 없으므로 관찰·추론·검증의 구분과 증거 수집 순서를 먼저 정한다.

## What Changes

- 실습자가 증거를 수집하고 보류 조건을 판정할 수 있는 한국어 체크리스트를 작성한다.
- OOM Crash, CPU Latency, Deadlock을 각각 하나의 GitHub Issue로 옮길 수 있는 빈 양식으로 제공한다.
- 실측 전에는 수치·결과·로그를 채우지 않는다. 실습 뒤에는 같은 조건의 전후 자료로 판단할 수 있게 한다.

## Capabilities

### New Capabilities

- `incident-reporting`: PID·시각별 증거와 변경 전후의 결과를 연결하고 근거가 부족하면 원인 판정을 보류하는 보고 절차.

### Modified Capabilities

없음.

## Impact

대상은 B4-2의 로컬 Markdown 문서와 OpenSpec 계획이다. 앱·관제 코드와 운영 환경은 바꾸지 않는다. Linux 실행, 장애 유발, 네트워크 접근, 외부 게시, 제출, 선택 과제인 스케줄러 분석은 이번 작업에서 제외한다.
