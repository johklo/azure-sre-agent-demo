<#
.SYNOPSIS
    시나리오 1 복구 — 트래픽을 정상 리비전으로 되돌린다.
.DESCRIPTION
    Azure SRE Agent가 자율 모드에서 수행하는 조치와 동일하다.
    에이전트가 먼저 롤백했다면 이 스크립트는 멱등하게 같은 상태를 유지한다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

$baseline = if ($s.baselineRevision) { $s.baselineRevision } else { "$($Cfg.ApiApp)--v1-0" }

Write-Step "트래픽을 $baseline 으로 100% 되돌린다"
Invoke-Az @(
    'containerapp', 'ingress', 'traffic', 'set',
    '-g', $s.resourceGroup, '-n', $Cfg.ApiApp,
    '--revision-weight', "$baseline=100",
    '-o', 'none'
) | Out-Null

if ($s.badRevision) {
    Write-Step "불량 리비전 $($s.badRevision) 비활성화"
    & az containerapp revision deactivate -g $s.resourceGroup -n $Cfg.ApiApp `
        --revision $s.badRevision -o none 2>$null
}

az containerapp revision list -g $s.resourceGroup -n $Cfg.ApiApp `
    --query "[].{revision:name, active:properties.active, traffic:properties.trafficWeight}" -o table

Write-Ok "복구 완료"
