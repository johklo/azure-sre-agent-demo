<#
.SYNOPSIS
    데모 환경 상태를 한눈에 본다. 무대에 오르기 직전 점검용.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "애플리케이션"
try {
    $st = Invoke-RestMethod -Uri "$($s.apiUrl)/api/status" -TimeoutSec 10
    Write-Ok "$($st.version) / $($st.revision) / rss $($st.rssMb)MB / uptime $($st.uptimeSec)s"
    $inject = @()
    if ($st.chaos.errorRate -gt 0) { $inject += "오류 $($st.chaos.errorRate)%" }
    if ($st.chaos.leaking)         { $inject += '메모리 누수' }
    if ($st.chaos.latencyMs -gt 0) { $inject += "지연 $($st.chaos.latencyMs)ms" }
    if ($inject) { Write-Host "    장애 주입 활성: $($inject -join ', ')" -ForegroundColor Red }
    else { Write-Ok '장애 주입 없음' }
} catch {
    Write-Host "    응답 없음: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Step "데이터베이스"
try {
    $o = Invoke-RestMethod -Uri "$($s.apiUrl)/api/orders" -TimeoutSec 10
    Write-Ok "주문 $($o.orders.Count)건 조회됨"
} catch {
    Write-Host "    조회 실패 — 방화벽 규칙을 확인한다" -ForegroundColor Red
}

Write-Step "리비전"
& az containerapp revision list -g $s.resourceGroup -n $Cfg.ApiApp `
    --query "[].{revision:name, active:properties.active, traffic:properties.trafficWeight, replicas:properties.replicas}" -o table

Write-Step "방화벽 규칙"
& az postgres flexible-server firewall-rule list -g $s.resourceGroup -s $s.pgName `
    --query "[].{name:name, start:startIpAddress, end:endIpAddress}" -o table

Write-Step "발생 중인 경보 (최근 1시간)"
$alerts = Get-FiredAlert -SubscriptionId $s.subscriptionId -ResourceGroup $s.resourceGroup
$open = $alerts | Where-Object { $_.properties.essentials.monitorCondition -eq 'Fired' -and $_.properties.essentials.alertState -ne 'Closed' }
if ($open) {
    $open | Select-Object `
        @{ n = 'rule'; e = { $_.name } },
        @{ n = 'sev'; e = { $_.properties.essentials.severity } },
        @{ n = 'state'; e = { $_.properties.essentials.alertState } },
        @{ n = 'fired'; e = { $_.properties.essentials.startDateTime } } |
        Sort-Object fired | Format-Table -AutoSize
} else {
    Write-Ok '활성 경보 없음'
}

Write-Host ""
Write-Host "  대시보드 : $($s.apiUrl)" -ForegroundColor Yellow
Write-Host "  에이전트 : https://sre.azure.com" -ForegroundColor Yellow
