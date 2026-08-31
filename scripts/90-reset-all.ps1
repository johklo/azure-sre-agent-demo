<#
.SYNOPSIS
    모든 장애 주입을 되돌려 데모를 처음 상태로 만든다.
.DESCRIPTION
    무대에 오르기 전, 그리고 시나리오 사이에 실행한다. 세 시나리오 모두 멱등하게
    복구하므로 어느 상태에서 실행해도 안전하다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "1/4 방화벽 규칙 확인"
$fw = & az postgres flexible-server firewall-rule list -g $s.resourceGroup -s $s.pgName `
    --query "[?name=='AllowAllAzureServices'] | [0].name" -o tsv 2>$null
if (-not $fw) {
    & az postgres flexible-server firewall-rule create -g $s.resourceGroup -s $s.pgName `
        -n AllowAllAzureServices --start-ip-address 0.0.0.0 --end-ip-address 0.0.0.0 -o none
    Write-Ok "규칙 재생성"
} else {
    Write-Ok "정상"
}

Write-Step "2/4 트래픽 라우팅 확인"
$baseline = if ($s.baselineRevision) { $s.baselineRevision } else { "$($Cfg.ApiApp)--v1-0" }
& az containerapp ingress traffic set -g $s.resourceGroup -n $Cfg.ApiApp `
    --revision-weight "$baseline=100" -o none 2>$null

# 기준 리비전 외에는 전부 내린다. 주입 스크립트가 만든 것뿐 아니라 에이전트가
# 완화 과정에서 만든 리비전도 함께 정리된다.
$stray = & az containerapp revision list -g $s.resourceGroup -n $Cfg.ApiApp `
    --query "[?properties.active && name!='$baseline'].name" -o tsv 2>$null
foreach ($rev in $stray) {
    if ($rev) {
        & az containerapp revision deactivate -g $s.resourceGroup -n $Cfg.ApiApp --revision $rev -o none 2>$null
        Write-Ok "비활성화: $rev"
    }
}
Write-Ok "$baseline 이 트래픽 100%"

Write-Step "3/4 런타임 장애 주입 초기화"
try {
    $r = Invoke-RestMethod -Method Post -Uri "$($s.apiUrl)/chaos/reset" `
        -Headers @{ 'x-chaos-key' = $s.chaosKey } -TimeoutSec 10
    Write-Ok ($r | ConvertTo-Json -Compress)
} catch {
    Write-Host "    앱 미응답 — 리비전을 재시작한다" -ForegroundColor Yellow
    & az containerapp revision restart -g $s.resourceGroup -n $Cfg.ApiApp `
        --revision $baseline -o none 2>$null
}

Write-Step "4/4 이전 경보 닫기"
$alerts = Get-FiredAlert -SubscriptionId $s.subscriptionId -ResourceGroup $s.resourceGroup -TimeRange '1d'
$open = $alerts | Where-Object { $_.properties.essentials.alertState -ne 'Closed' }
if ($open) {
    foreach ($a in $open) {
        if (Close-FiredAlert -AlertId $a.id) { Write-Ok "닫음: $($a.name)" }
        else { Write-Host "    실패: $($a.name)" -ForegroundColor Yellow }
    }
} else {
    Write-Ok '닫을 경보 없음'
}

Write-Host ""
Write-Host "  대시보드: $($s.apiUrl)" -ForegroundColor Yellow
Write-Host "  경보 목록 API 는 몇 분 캐시된다. 99-status.ps1 이 방금 닫은 경보를" -ForegroundColor DarkGray
Write-Host "  잠시 더 보여줘도 실제 상태는 Closed 다." -ForegroundColor DarkGray
Write-Host "  에이전트 포털에 남은 스레드는 직접 닫는다." -ForegroundColor DarkGray
