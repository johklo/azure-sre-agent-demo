<#
.SYNOPSIS
    Azure SRE Agent 데모 워크로드를 배포한다.
.DESCRIPTION
    리소스 그룹 생성 → 플랫폼(ACR, Log Analytics, App Insights, Container Apps 환경,
    PostgreSQL) 배포 → ACR 원격 빌드 → 워크로드(Container Apps, 경보 규칙) 배포 순으로
    진행한다. Docker 데몬은 필요 없다. 전체 15~20분 정도 걸린다.
#>
[CmdletBinding()]
param(
    [string]$Location,
    [switch]$SkipBuild
)

. (Join-Path $PSScriptRoot '_common.ps1')

if ($Location) { $Cfg.Location = $Location }

$rg = $Cfg.ResourceGroup
$loc = $Cfg.Location
$prefix = $Cfg.NamePrefix

Write-Step "구독 확인"
$acct = az account show -o json | ConvertFrom-Json
Write-Ok "$($acct.name) / $($acct.id)"

Write-Step "리소스 그룹 $rg ($loc)"
Invoke-Az @('group', 'create', '-n', $rg, '-l', $loc, '--tags', 'demo=sre-agent', "owner=$env:USERNAME") | Out-Null
Write-Ok "준비 완료"

# 비밀값은 최초 1회만 생성하고 이후 재사용한다.
$state = @{}
if (Test-Path $StateFile) {
    (Get-Content $StateFile -Raw | ConvertFrom-Json).PSObject.Properties |
        ForEach-Object { $state[$_.Name] = $_.Value }
}
if (-not $state.pgPassword) {
    $state.pgPassword = 'Ctso!' + [Convert]::ToBase64String([Guid]::NewGuid().ToByteArray()).TrimEnd('=').Replace('/', 'x').Replace('+', 'y')
}
if (-not $state.chaosKey) {
    $state.chaosKey = [Guid]::NewGuid().ToString('N')
}
Set-DemoState $state

Write-Step "플랫폼 배포 (PostgreSQL 때문에 8~12분 소요)"
$platformOut = Invoke-Az @(
    'deployment', 'group', 'create',
    '-g', $rg,
    '-n', "$prefix-platform",
    '-f', (Join-Path $Root 'infra\platform.bicep'),
    '-p', "namePrefix=$prefix", "location=$loc", "pgAdminPassword=$($state.pgPassword)",
    '--query', 'properties.outputs', '-o', 'json'
)
$p = ($platformOut | Out-String | ConvertFrom-Json)

Set-DemoState @{
    resourceGroup   = $rg
    location        = $loc
    namePrefix      = $prefix
    subscriptionId  = $acct.id
    acrName         = $p.acrName.value
    acrLoginServer  = $p.acrLoginServer.value
    envId           = $p.envId.value
    uamiId          = $p.uamiId.value
    lawId           = $p.lawId.value
    appInsightsName = $p.appInsightsName.value
    aiConnString    = $p.appInsightsConnectionString.value
    pgName          = $p.pgName.value
    pgFqdn          = $p.pgFqdn.value
    pgAdminUser     = $p.pgAdminUser.value
    pgDatabase      = $p.pgDatabase.value
}
Write-Ok "레지스트리 $($p.acrLoginServer.value)"
Write-Ok "PostgreSQL $($p.pgFqdn.value)"

$image = "$($p.acrLoginServer.value)/contoso-order-api:v1"
if (-not $SkipBuild) {
    Write-Step "컨테이너 이미지 원격 빌드 (ACR Tasks, 로컬 Docker 불필요)"
    Invoke-Az @(
        'acr', 'build',
        '-r', $p.acrName.value,
        '-t', 'contoso-order-api:v1',
        '-t', 'contoso-order-api:latest',
        (Join-Path $Root 'app')
    ) | Out-Null
    Write-Ok $image
}

Write-Step "워크로드 및 경보 규칙 배포"
$workloadOut = Invoke-Az @(
    'deployment', 'group', 'create',
    '-g', $rg,
    '-n', "$prefix-workload",
    '-f', (Join-Path $Root 'infra\workload.bicep'),
    '-p',
    "namePrefix=$prefix",
    "location=$loc",
    "envId=$($p.envId.value)",
    "uamiId=$($p.uamiId.value)",
    "acrLoginServer=$($p.acrLoginServer.value)",
    "image=$image",
    "lawId=$($p.lawId.value)",
    "appInsightsConnectionString=$($p.appInsightsConnectionString.value)",
    "pgFqdn=$($p.pgFqdn.value)",
    "pgAdminUser=$($p.pgAdminUser.value)",
    "pgDatabase=$($p.pgDatabase.value)",
    "pgAdminPassword=$($state.pgPassword)",
    "chaosKey=$($state.chaosKey)",
    'buildVersion=v1.0',
    'chaosErrorRate=0',
    'revisionSuffix=v1-0',
    '--query', 'properties.outputs', '-o', 'json'
)
$w = ($workloadOut | Out-String | ConvertFrom-Json)

Set-DemoState @{
    apiUrl   = $w.apiUrl.value
    apiFqdn  = $w.apiFqdn.value
    image    = $image
    imageRepo = "$($p.acrLoginServer.value)/contoso-order-api"
    baselineRevision = "$($Cfg.ApiApp)--v1-0"
}

Write-Step "배포 완료"
Write-Host ""
Write-Host "  주문 API      : $($w.apiUrl.value)" -ForegroundColor Yellow
Write-Host "  리소스 그룹    : $rg"
Write-Host "  Application Insights : $($p.appInsightsName.value)"
Write-Host "  상태 파일      : $StateFile"
Write-Host ""
Write-Host "  다음 단계: scripts\01-grant-agent-access.ps1 로 SRE Agent 권한을 부여한다." -ForegroundColor Cyan
