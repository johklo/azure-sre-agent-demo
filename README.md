# Azure SRE Agent 데모 — Contoso 주문 API

Azure Container Apps에서 돌아가는 주문 API에 장애를 주입하고, Azure SRE Agent가
경보를 감지해 조사하고 완화하는 과정을 무대에서 보여주는 데모다.

인프라, 애플리케이션, 장애 주입 스크립트, 무대 진행표가 모두 들어 있다. 배포부터
시연, 정리까지 스크립트로 돌아간다.

## Azure SRE Agent 개요

Azure 리소스, 관측 도구, 인시던트 플랫폼, 소스 저장소에 연결해 운영 작업을
수행하는 에이전트다. 2026년 8월 GA됐다.

### 동작 패턴

에이전트가 일하는 방식은 세 가지다.

| 패턴 | 내용 |
|---|---|
| 인시던트 자동화 | 경보 발생 시 모니터링 도구를 조회하고 신호를 상관 분석해 원인을 좁힌 뒤 완화를 제안하거나 실행한다 |
| 예약 워크플로 | 헬스 체크, 컴플라이언스 점검, 정기 운영 작업을 일정에 따라 돌린다 |
| 조사와 자문 | "지난 한 시간에 뭐가 바뀌었나" 같은 자연어 질문에 근거를 붙여 답한다 |

### 신호 수집과 상관 분석

인시던트 하나를 두고 여러 출처를 엮는다. 메모리 관련 장애라면 Application
Insights에서 경보 40분 전에 시작된 메모리 추세를 찾고, 두 시간 전 GitHub 배포
이벤트와 연결한 뒤, 해당 커밋을 지목하고 파드 재시작이나 스케일 임계값 조정을
제안하는 식이다.

같은 규칙에서 반복 발생하는 경보는 하나의 조사 스레드로 병합한다. 재조사
쿨다운은 기본 3시간이다.

### 실행 모드

| 모드 | 동작 |
|---|---|
| Review | 조치를 제안하고 승인을 기다린다 |
| Autonomous | 조사와 완화를 스스로 수행한다 |

응답 플랜 단위로 지정한다. 처음에는 Review로 두고 행동을 검증한 뒤 Autonomous로
올리는 순서를 권장한다.

### 확장점

| 확장점 | 용도 |
|---|---|
| 스킬 | Azure CLI 스크립트, 마켓플레이스 런북 등 개별 능력 추가 |
| 커스텀 에이전트 | 특정 운영 도메인 전담 에이전트. 기본 제공 전문 에이전트도 있다 |
| Python 도구 | 설정으로 안 되는 로직, 데이터 변환, API 연동 |
| MCP 서버 | Datadog, Splunk, New Relic, Dynatrace, Elasticsearch 등 파트너 커넥터와 임의의 MCP 도구 |
| 에이전트 훅 | 도구 실행 후, 에이전트 정지 시 등 특정 시점에 실행되는 자동화. 정책 강제와 승인 연동에 쓴다 |

### 연동

| 분류 | 대상 |
|---|---|
| 모니터링 | Azure Monitor, Application Insights, Log Analytics |
| 인시던트 | Azure Monitor 경보, PagerDuty, ServiceNow |
| 소스·CI/CD | GitHub, Azure DevOps |
| 데이터 | Azure Data Explorer(Kusto), MCP 서버 |
| 알림 | Microsoft Teams, Outlook |

### 보안과 거버넌스

- 네트워크: VNet 통합으로 에이전트 트래픽을 사용자 가상 네트워크로 보낸다. NSG
  규칙과 프라이빗 DNS가 그대로 적용되므로 프라이빗 엔드포인트에 접근할 수 있다
- 인증·인가: 관리 ID로 인증하고 Azure RBAC 범위 안에서만 동작한다. 부여한 역할이
  곧 에이전트의 행동 반경이다
- 도구 접근 정책: 도구마다 allow, ask, deny를 지정한다. 관리자가 전역 가드레일을
  걸고 팀이 커스텀 에이전트 단위로 조정한다
- 감사: 모든 도구 호출이 거버넌스 검사를 거치고 감사 로그에 남는다
- IaC: 에이전트, 네트워크 구성, 아이덴티티, 도구 정책을 Bicep과 Azure CLI로 배포한다

### 메모리

이전 조사에서 얻은 근본 원인, 해결 절차, 운영 패턴을 유지한다. 반복되는 장애
패턴을 인식하고 다음 조사의 시작점으로 재사용한다. 당직 인계나 신규 인원 온보딩에
쓰이는 지점이다.

### 과금

상시 요금과 사용량 요금(Azure Agent Unit)으로 나뉜다. 신규 고객은 30일간 상시
요금 없이 평가할 수 있고, 이 기간에는 에이전트가 실제로 일한 만큼만 낸다.

### 이 데모가 다루는 범위

| 기능 | 데모에서 |
|---|---|
| 인시던트 자동화 | 사용. Azure Monitor 경보 4종을 스캔해 조사 스레드를 연다 |
| Autonomous 실행 | 사용. 트래픽 롤백까지 사람 개입 없이 수행한다 |
| 신호 상관 분석 | 사용. 경보, 컨테이너 로그, 메트릭, Azure 활동 로그를 엮는다 |
| 커스텀 에이전트 | 사용. `alert-investigator`, `remediation-advisor` |
| 스킬 | 사용. `investigate-azure-alerts`, `triage-app-errors` |
| 훅 | 사용. `deny-prod-deletes`, `require-approval-for-restarts` |
| 예약 작업 | 사용. `daily-health-check` |
| 조사와 자문 | 사용. 무대에서 자연어 질의로 보여준다 |
| GitHub 연동 | 미사용. `-GitHubRepo`로 켤 수 있다 |
| PagerDuty·ServiceNow | 미사용 |
| MCP 커넥터 | 미사용 |
| VNet 통합 | 미사용 |

## 데모 구성

```
                    ┌──────────────────────┐
   합성 트래픽 ────▶ │  ca-order-api        │ ──▶ PostgreSQL Flexible Server
   (ca-loadgen)     │  Container Apps      │      (orders DB)
                    │  리비전 v1-0 / v1-1  │
                    └──────────┬───────────┘
                               │ stdout / 메트릭 / 추적
                               ▼
                 Log Analytics + Application Insights
                               │
                               ▼
                    Azure Monitor 경보 규칙 4종
                               │ 1분 간격 스캔
                               ▼
                       Azure SRE Agent
```

SRE Agent는 별도의 액션 그룹이나 웹훅 없이 Azure Monitor 경보를 1분마다 직접
스캔한다. 경보가 발생하면 조사 스레드를 열고, 연결된 로그 소스와 Azure 리소스를
조회해 원인을 좁힌 뒤 완화 조치를 제안하거나 실행한다.

배포되는 리소스는 다음과 같다.

| 리소스 | 이름 | 용도 |
|---|---|---|
| Container Apps 환경 | `cae-sredemo` | 워크로드 실행 환경 |
| Container App | `ca-order-api` | 주문 API. 리비전 다중 모드 |
| Container App | `ca-loadgen` | 초당 5요청 합성 트래픽 |
| PostgreSQL Flexible Server | `pg-sredemo-*` | 주문 데이터. Burstable B1ms |
| Container Registry | `acrsredemo*` | 이미지 저장소. Basic |
| Log Analytics | `log-sredemo` | 컨테이너 콘솔 로그 |
| Application Insights | `appi-sredemo` | 요청·종속성·예외 추적 |
| 메트릭 경보 3종 | `alert-sredemo-order-api-*` | 5xx, 재시작, 메모리 |
| 로그 검색 경보 1종 | `alert-sredemo-orders-db-unreachable` | DB 연결 실패 |

## 사전 요구사항

| 항목 | 조건 |
|---|---|
| Azure CLI | 2.60 이상. `az login` 완료 |
| PowerShell | 7 이상 |
| 구독 권한 | Owner, 또는 Contributor + User Access Administrator |
| Docker | 불필요. 이미지는 ACR Tasks가 원격 빌드한다 |
| 리전 | 기본값 Korea Central. SRE Agent 지원 리전이다 |

## 배포

```powershell
git clone https://github.com/johklo/azure-sre-agent-demo.git
cd azure-sre-agent-demo
pwsh .\scripts\00-deploy.ps1
```

리소스 그룹 생성, 플랫폼 배포, 이미지 원격 빌드, 워크로드 배포를 순서대로 진행한다.
PostgreSQL 프로비저닝이 가장 오래 걸려 전체 15~20분 정도 소요된다.

생성한 비밀값과 리소스 식별자는 `.demo-state.json`에 저장하고 이후 모든 스크립트가
이 파일을 읽는다. 이 파일은 `.gitignore`에 등록되어 있다.

배포가 끝나면 출력된 주문 API URL을 열어 대시보드가 뜨는지 확인한다.

## SRE Agent 배포

에이전트도 코드로 배포한다. `microsoft/sre-agent` 템플릿 저장소의
`azmon-lawappinsights` 레시피를 쓴다.

```powershell
pwsh .\scripts\02-deploy-agent.ps1
```

이 스크립트가 하는 일은 다음과 같다.

1. `jq`와 `python3` + PyYAML을 확인하고, winget으로 설치한 `jq`가 현재 PATH에
   없으면 경로를 보강한다
2. 템플릿 저장소를 `.sre-agent-templates`에 clone한다
3. 데모 환경의 Log Analytics와 Application Insights를 커넥터로 지정해 에이전트
   설정을 생성한다
4. Bicep으로 에이전트를 배포하고, 데이터 플레인 설정을 적용한다

레시피가 함께 구성하는 항목은 다음과 같다.

| 항목 | 내용 |
|---|---|
| 인시던트 플랫폼 | Azure Monitor |
| 응답 플랜 | `azmon-sev01` — Sev0, Sev1 자율 처리 |
| 커넥터 | Application Insights, Log Analytics |
| 스킬 | `investigate-azure-alerts`, `triage-app-errors` |
| 서브에이전트 | `alert-investigator`, `remediation-advisor` |
| 훅 | `deny-prod-deletes`, `require-approval-for-restarts` |
| 예약 작업 | `daily-health-check` (매일 08:00 UTC) |

포털 마법사로 만들고 싶으면 <https://sre.azure.com>에서 **Create agent**를 쓴다.
그 경우 인시던트 플랫폼과 커넥터, 응답 플랜을 직접 설정해야 한다.

템플릿의 `main.bicep`은 리전 허용 목록이 네 곳으로 고정돼 있다. 리소스 공급자는
Korea Central을 지원하므로 `02-deploy-agent.ps1`이 목록을 넓혀 패치한다. 저장소를
새로 clone하면 패치도 다시 적용된다.

레시피의 응답 플랜 스펙에는 `deepInvestigationEnabled` 필드가 있는데 현재 데이터
플레인 API가 받지 않는다. 그대로 두면 응답 플랜 생성이 400으로 실패하고 경보가
에이전트로 라우팅되지 않는다. 스크립트가 이 줄을 제거한다.

레시피는 GitHub 저장소 커넥터도 포함한다. 저장소를 지정하지 않으면 배포 중
브라우저 OAuth 승인을 4분간 기다리므로 스크립트가 기본으로 제외한다. 배포
상관관계 분석에 저장소를 쓰려면 `-GitHubRepo owner/repo`로 넘긴다.

### 완화 권한 부여

레시피는 읽기 전용 역할만 붙인다. 트래픽 롤백이나 방화벽 복구를 시키려면 권한을
추가한다.

```powershell
pwsh .\scripts\01-grant-agent-access.ps1
```

| 역할 | 범위 | 이유 |
|---|---|---|
| Monitoring Contributor | 구독 | 경보 스캔과 확인 처리에 필수 |
| Contributor | `rg-sreagent-demo` | 트래픽 롤백, 리비전 재시작, 방화벽 복구 |
| Log Analytics Reader | `rg-sreagent-demo` | 로그 조회 |
| Monitoring Reader | `rg-sreagent-demo` | 메트릭 조회 |

에이전트는 구독 전체의 Azure Monitor 경보를 스캔한다. 같은 구독에 데모와 무관한
경보가 살아 있으면 무대에서 엉뚱한 스레드가 뜬다. 응답 플랜의 **Title contains**에
`sredemo` 또는 `Contoso`를 넣어 데모 경보만 걸리게 한다.

Monitoring Contributor 역할이 반영되기까지 몇 분 걸린다. 경보가 에이전트에 안 뜨면
역할 전파를 먼저 의심한다.

기본 실행 모드는 Review다. 무대에서 자율 조치를 보여주려면 포털의 응답 플랜에서
자율 수준을 Autonomous로 바꾼다.

## 시나리오

| # | 시나리오 | 주입 명령 | 증상까지 | 경보까지 | 에이전트가 잡아내는 근거 |
|---|---|---|---|---|---|
| 1 | 잘못된 배포로 5xx 급증 | `chaos-1-bad-deploy.ps1` | 리비전 배포 후 즉시 | 3~4분 | 새 리비전 생성 시각과 오류 급증 시각의 일치, 로그의 `ORD-5001` 스택 |
| 2 | 주문 DB 연결 차단 | `chaos-2-db-down.ps1` | 즉시 | 5~6분 | 활동 로그의 방화벽 규칙 삭제 기록, 로그의 `ORD-5030` |
| 3 | 메모리 누수로 OOM 재시작 | `chaos-3-memory-leak.ps1` | 60~90초 | 4~5분 | RSS 증가 추세, `RestartCount` 상승, 로그의 캐시 증가 경고 |

측정값은 실제 실행 기준이다. 경보까지의 시간은 메트릭 경보가 1분, 로그 검색 경보가
5분 주기로 평가하기 때문에 생기는 하한이다.

세 시나리오는 각각 하나의 경보 규칙에만 대응한다. 5xx 경보는 `statusCode` 503을
제외하므로 DB 장애가 5xx 경보까지 같이 울리지 않는다.

각 시나리오의 복구 스크립트는 에이전트가 자율 모드에서 실행하는 조치와 같은 동작을
한다. 에이전트가 먼저 복구했다면 스크립트는 같은 상태를 유지한다.

```powershell
pwsh .\scripts\restore-1-bad-deploy.ps1
pwsh .\scripts\restore-2-db-down.ps1
pwsh .\scripts\restore-3-memory-leak.ps1
```

무대에 오르기 전과 시나리오 사이에는 전체 초기화를 돌린다.

```powershell
pwsh .\scripts\90-reset-all.ps1
pwsh .\scripts\99-status.ps1
```

## 스크립트

| 파일 | 하는 일 |
|---|---|
| `00-deploy.ps1` | 전체 환경 배포 |
| `01-grant-agent-access.ps1` | 에이전트 관리 ID에 완화 조치용 RBAC 부여 |
| `02-deploy-agent.ps1` | SRE Agent를 레시피로 배포 |
| `chaos-1-bad-deploy.ps1` | 오류율 35%를 담은 새 리비전 배포 |
| `restore-1-bad-deploy.ps1` | 트래픽을 기준 리비전으로 롤백하고 불량 리비전 비활성화 |
| `chaos-2-db-down.ps1` | PostgreSQL 방화벽 규칙 삭제 |
| `restore-2-db-down.ps1` | 방화벽 규칙 재생성 |
| `chaos-3-memory-leak.ps1` | 초당 16MiB 버퍼 누수 시작 |
| `restore-3-memory-leak.ps1` | 누수 중단 후 리비전 재시작 |
| `90-reset-all.ps1` | 세 시나리오를 초기화하고 이전 경보를 닫는다 |
| `99-status.ps1` | 앱·DB·리비전·방화벽·경보 상태 점검 |
| `99-teardown.ps1` | 리소스 그룹 삭제 |

## 검증 결과

시나리오 1을 자율 모드로 실행해 전체 사슬을 확인했다.

| 경과 | 사건 |
|---|---|
| 00:00 | `chaos-1-bad-deploy.ps1` 실행. 오류율 35% 리비전 배포 |
| 01:30 | 새 리비전이 트래픽 100% 수신. 5xx 발생 시작 |
| 04:00 | `alert-sredemo-order-api-5xx` Sev1 발생 |
| 09:00 | 에이전트가 경보를 Acknowledged로 바꾸고 조사 스레드 개시 |
| 13:00 | 에이전트가 트래픽을 정상 리비전으로 롤백. 오류율 0% 복귀 |

사람이 한 조작은 첫 줄의 스크립트 실행 하나뿐이다.

## 애플리케이션

`app/server.js`는 Express 기반 주문 API다. 장애 주입은 두 경로로 넣는다.

- 환경 변수 `CHAOS_ERROR_RATE`, `CHAOS_LATENCY_MS`, `CHAOS_LEAK`로 리비전 배포 시점에
  고정한다. 시나리오 1이 이 경로를 쓴다.
- `/chaos/*` 엔드포인트로 실행 중에 토글한다. 시나리오 3이 이 경로를 쓴다.
  `x-chaos-key` 헤더로 보호하며 키는 `.demo-state.json`에 있다.

`/healthz`는 앱이 실제로 죽기 전까지 계속 200을 반환한다. 프로브가 빨간불이면
에이전트가 원인을 찾을 필요가 없어지므로, 겉으로는 멀쩡한 상태에서 조사가 시작되게
설계했다.

PostgreSQL 연결 풀은 `maxLifetimeSeconds`를 30초로 잡아 커넥션을 계속 재생성한다.
이 설정이 없으면 방화벽 규칙을 지워도 이미 열린 소켓으로 계속 질의가 성공해서
장애가 겉으로 드러나지 않는다.

로그는 전부 JSON 한 줄로 stdout에 쓴다. Container Apps가 이를 Log Analytics의
`ContainerAppConsoleLogs_CL` 테이블로 보내고, 에이전트는 이 테이블을 조회한다.

## 비용

| 리소스 | 대략 |
|---|---|
| Container Apps 2개 (합계 0.75 vCPU 상시) | 하루 3~4천원 |
| PostgreSQL B1ms + 32GB | 하루 2~3천원 |
| Log Analytics + App Insights | 트래픽 5rps 기준 하루 1천원 미만 |
| Container Registry Basic | 하루 200원 |
| SRE Agent | 상시 요금 + 사용량(Azure Agent Unit). 신규 고객은 30일간 상시 요금 면제 |

## 정리

```powershell
pwsh .\scripts\99-teardown.ps1 -IncludeAgent
```

SRE Agent는 상시 요금이 붙으므로 행사가 끝나면 워크로드와 함께 반드시 삭제한다.
`-IncludeAgent`를 빼면 워크로드 리소스 그룹만 지운다.
