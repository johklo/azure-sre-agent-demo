<#
.SYNOPSIS
    SRE Agent에 데모 리소스 접근 권한을 부여한다.
.DESCRIPTION
    에이전트는 https://sre.azure.com 마법사로 먼저 만든다. 이 스크립트는 그 뒤에
    에이전트의 관리 ID를 찾아 필요한 역할을 붙인다.

      구독 범위    Monitoring Contributor  — Azure Monitor 경보 스캔에 필수
      데모 RG 범위 Contributor             — 트래픽 롤백, 리비전 재시작, 방화벽 복구
      데모 RG 범위 Log Analytics Reader    — 로그 조회
      데모 RG 범위 Monitoring Reader       — 메트릭 조회

    -PrincipalId 를 직접 넘기면 에이전트 조회 단계를 건너뛴다.
#>
[CmdletBinding()]
param(
    [string]$AgentName,
    [string]$AgentResourceGroup,
    [string]$PrincipalId
)

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

if (-not $AgentName) { $AgentName = $Cfg.AgentName }
if (-not $AgentResourceGroup) { $AgentResourceGroup = $Cfg.AgentRG }

if (-not $PrincipalId) {
    Write-Step "SRE Agent $AgentName 의 관리 ID 조회"
    $agentJson = & az resource show `
        --resource-type 'Microsoft.App/agents' `
        -n $AgentName -g $AgentResourceGroup -o json 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "    에이전트를 찾지 못했다. https://sre.azure.com 에서 먼저 생성한 뒤" -ForegroundColor Yellow
        Write-Host "    -AgentName / -AgentResourceGroup 또는 -PrincipalId 를 넘겨 다시 실행한다." -ForegroundColor Yellow
        throw "Microsoft.App/agents/$AgentName 없음 (RG: $AgentResourceGroup)"
    }
    $agent = $agentJson | ConvertFrom-Json

    # 커넥터 인증과 RBAC에는 사용자 할당 ID(UAMI)를 쓴다.
    $uami = $agent.identity.userAssignedIdentities.PSObject.Properties | Select-Object -First 1
    if ($uami) {
        $PrincipalId = $uami.Value.principalId
        Write-Ok "UAMI $($uami.Name)"
    } else {
        $PrincipalId = $agent.identity.principalId
        Write-Ok "시스템 할당 ID"
    }
}
Write-Ok "principalId = $PrincipalId"

$subScope = "/subscriptions/$($s.subscriptionId)"
$rgScope = "$subScope/resourceGroups/$($s.resourceGroup)"

$assignments = @(
    @{ Role = 'Monitoring Contributor'; Scope = $subScope; Why = '경보 스캔 및 확인 처리' }
    @{ Role = 'Contributor';            Scope = $rgScope;  Why = '완화 조치 실행' }
    @{ Role = 'Log Analytics Reader';   Scope = $rgScope;  Why = '로그 조회' }
    @{ Role = 'Monitoring Reader';      Scope = $rgScope;  Why = '메트릭 조회' }
)

foreach ($a in $assignments) {
    Write-Step "$($a.Role)  →  $($a.Scope)"
    $existing = & az role assignment list --assignee $PrincipalId --scope $a.Scope `
        --role $a.Role --query "[0].id" -o tsv 2>$null
    if ($existing) {
        Write-Ok "이미 부여됨 ($($a.Why))"
        continue
    }
    Invoke-Az @(
        'role', 'assignment', 'create',
        '--assignee-object-id', $PrincipalId,
        '--assignee-principal-type', 'ServicePrincipal',
        '--role', $a.Role,
        '--scope', $a.Scope,
        '-o', 'none'
    ) | Out-Null
    Write-Ok "부여 완료 ($($a.Why))"
}

Set-DemoState @{ agentName = $AgentName; agentResourceGroup = $AgentResourceGroup; agentPrincipalId = $PrincipalId }

Write-Step "다음 단계"
@"
    1. https://sre.azure.com → 에이전트 선택
    2. Builder > Incident response plan 확인
         - 02-deploy-agent.ps1 이 Azure Monitor 플랫폼과 커넥터는 이미 붙였다
         - 응답 플랜(azmon-sev01)이 없으면 여기서 직접 만든다
           심각도 Sev0, Sev1 / 자율 수준은 리허설 Review, 본 시연 Autonomous
         - 인시던트 플랫폼 연결 시 자동 생성되는 quickstart 플랜이 함께 있으면
           중복 라우팅이 나므로 하나만 남긴다
    3. 응답 플랜의 Title contains 에 sredemo 를 넣어 데모 경보만 걸리게 한다
    4. (선택) 코드 저장소 연결 — 배포 상관관계 분석에 쓰인다
         02-deploy-agent.ps1 -GitHubRepo owner/repo 로 배포하거나 포털에서 연결

    역할 전파에 몇 분 걸린다. 바로 시나리오를 돌리지 말고 기다린다.
"@ | Write-Host
