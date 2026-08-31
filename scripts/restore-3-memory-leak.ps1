<#
.SYNOPSIS
    시나리오 3 복구 — 누수를 멈추고 replica를 새로 띄운다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "누수 중단 및 주입 상태 초기화"
try {
    Invoke-RestMethod -Method Post -Uri "$($s.apiUrl)/chaos/reset" `
        -Headers @{ 'x-chaos-key' = $s.chaosKey } | Out-Null
    Write-Ok "초기화 완료"
} catch {
    Write-Host "    앱이 응답하지 않는다. 리비전 재시작으로 처리한다." -ForegroundColor Yellow
}

Write-Step "활성 리비전 재시작"
$active = az containerapp revision list -g $s.resourceGroup -n $Cfg.ApiApp `
    --query "[?properties.active && properties.trafficWeight>\`0\`].name" -o tsv
foreach ($rev in $active) {
    az containerapp revision restart -g $s.resourceGroup -n $Cfg.ApiApp --revision $rev | Out-Null
    Write-Ok "재시작: $rev"
}
