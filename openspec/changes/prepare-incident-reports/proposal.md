## Why

응답이 끊겼을 때 앱이 종료됐는지, 살아 있는 스레드가 서로 기다리는지 구분하려고 실험 전에 수집 순서와 보고서 형식을 정했다. 이 문서는 당시 준비 범위를 설명한다. 실측 결과와 재현 방법은 [README](../../../README.md)에 있다.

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

초기 제안은 보고서 양식과 실습 준비 문서에 한정했다. 이후 Linux 실험에서 양식을 채웠고 [실행별 근거](../../../docs/incident-verification.md)와 [스케줄링 분석](../../../reports/scheduling.md)을 따로 정리했다.
