<#
.SYNOPSIS
    시나리오 1 — 잘못된 배포로 인한 HTTP 5xx 급증.
.DESCRIPTION
    오류율 35%가 박힌 새 Container Apps 리비전을 배포하고 트래픽을 100% 넘긴다.
    2~3분 안에 alert-*-order-api-5xx 경보가 발생하고, SRE Agent가 조사 스레드를 연다.

    리비전 접미사에 시각을 붙이므로 리허설을 몇 번 반복해도 이름이 충돌하지 않는다.
    생성한 리비전 이름은 .demo-state.json 에 기록해 복구 스크립트가 읽는다.
#>
[CmdletBinding()]
param([int]$ErrorRate = 35)

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

$suffix = 'bad-' + (Get-Date -Format 'HHmmss')
$badRevision = "$($Cfg.ApiApp)--$suffix"

Write-Step "잘못된 리비전 $suffix 배포 (오류율 $ErrorRate%)"
Invoke-Az @(
    'deployment', 'group', 'create',
    '-g', $s.resourceGroup, '-n', "$($s.namePrefix)-workload-bad",
    '-f', (Join-Path $Root 'infra\workload.bicep'),
    '-p',
    "namePrefix=$($s.namePrefix)",
    "location=$($s.location)",
    "envId=$($s.envId)",
    "uamiId=$($s.uamiId)",
    "acrLoginServer=$($s.acrLoginServer)",
    "image=$($s.image)",
    "lawId=$($s.lawId)",
    "appInsightsConnectionString=$($s.aiConnString)",
    "pgFqdn=$($s.pgFqdn)",
    "pgAdminUser=$($s.pgAdminUser)",
    "pgDatabase=$($s.pgDatabase)",
    "pgAdminPassword=$($s.pgPassword)",
    "chaosKey=$($s.chaosKey)",
    'buildVersion=v1.1',
    "chaosErrorRate=$ErrorRate",
    "revisionSuffix=$suffix",
    '-o', 'none'
) | Out-Null

Set-DemoState @{ badRevision = $badRevision }
Write-Ok "$badRevision 이 트래픽 100%를 받는다"

Write-Step "현재 리비전 상태"
az containerapp revision list -g $s.resourceGroup -n $Cfg.ApiApp `
    --query "[].{revision:name, active:properties.active, traffic:properties.trafficWeight, created:properties.createdTime}" -o table

Write-Host ""
Write-Host "  대시보드: $($s.apiUrl)" -ForegroundColor Yellow
Write-Host "  2~3분 뒤 경보 alert-$($s.namePrefix)-order-api-5xx 가 발생한다." -ForegroundColor Cyan
Write-Host "  복구: scripts\restore-1-bad-deploy.ps1" -ForegroundColor DarkGray
