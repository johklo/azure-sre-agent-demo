<#
.SYNOPSIS
    Azure SRE Agent를 코드로 배포한다.
.DESCRIPTION
    microsoft/sre-agent 템플릿 저장소의 azmon-lawappinsights 레시피를 쓴다.
    이 레시피는 Azure Monitor 인시던트 플랫폼, Sev0/Sev1 자율 응답 플랜,
    Log Analytics·Application Insights 커넥터, 조사용 스킬과 서브에이전트를
    한 번에 구성한다. 포털 마법사로 만든 뒤 손으로 설정하는 과정을 대체한다.

    00-deploy.ps1 로 워크로드를 먼저 배포해야 한다. 데모 리소스 그룹의 로그
    워크스페이스와 Application Insights를 커넥터로 연결하기 때문이다.

    배포 뒤 01-grant-agent-access.ps1 을 실행해 완화 조치용 권한을 추가한다.
    레시피가 붙이는 역할은 읽기 전용이라 트래픽 롤백이나 방화벽 복구를 못 한다.
.PARAMETER ModelProvider
    Anthropic 또는 Azure OpenAI. 구독과 리전에 따라 선택지가 다르다.
#>
[CmdletBinding()]
param(
    [string]$AgentName,
    [string]$AgentResourceGroup,
    [string]$Location,
    [ValidateSet('Anthropic', 'Azure OpenAI')]
    [string]$ModelProvider = 'Anthropic',
    [string]$GitHubRepo,
    [switch]$WhatIf
)

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

if (-not $AgentName)          { $AgentName = $Cfg.AgentName }
if (-not $AgentResourceGroup) { $AgentResourceGroup = $Cfg.AgentRG }
if (-not $Location)           { $Location = $s.location }

$templatesRoot = Join-Path $Root '.sre-agent-templates'
$templates = Join-Path $templatesRoot 'sreagent-templates'
$configDir = Join-Path $Root '.agent-config'

# winget으로 방금 설치한 도구는 현재 프로세스 PATH에 없다. 템플릿 스크립트가
# jq와 python3 를 이름으로 찾으므로 여기서 경로를 보강한다.
Write-Step "도구 확인"
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
    $jqDir = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter 'jq.exe' -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty DirectoryName
    if ($jqDir) { $env:PATH = "$jqDir;$env:PATH" }
}
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
    throw "jq 가 없다. winget install jqlang.jq 로 설치한 뒤 새 터미널에서 다시 실행한다."
}
Write-Ok "jq $(jq --version)"

$py = Get-Command python3 -ErrorAction SilentlyContinue
$yamlOk = $false
if ($py) {
    & $py.Source -c 'import yaml' 2>$null
    $yamlOk = ($LASTEXITCODE -eq 0)
}
if (-not $yamlOk) {
    $py = Get-Command python -ErrorAction SilentlyContinue
    if (-not $py) { throw 'python 이 없다.' }
    $shim = Join-Path (Split-Path $py.Source) 'python3.exe'
    if (-not (Test-Path $shim)) { Copy-Item $py.Source $shim }
    & $py.Source -m pip install --quiet pyyaml | Out-Null
    $env:PATH = "$(Split-Path $py.Source);$env:PATH"
}
Write-Ok "python3 + PyYAML"

Write-Step "템플릿 저장소"
if (-not (Test-Path $templates)) {
    & git clone --depth 1 https://github.com/microsoft/sre-agent.git $templatesRoot
    if ($LASTEXITCODE -ne 0) { throw '템플릿 저장소 clone 실패' }
    Write-Ok "clone 완료"
} else {
    Write-Ok "이미 있음: $templatesRoot"
}

Write-Step "에이전트 설정 생성 (레시피 azmon-lawappinsights)"
if (Test-Path $configDir) { Remove-Item $configDir -Recurse -Force }

$setValues = @{
    agentName        = $AgentName
    resourceGroup    = $AgentResourceGroup
    location         = $Location
    targetRGs        = $s.resourceGroup
    lawId            = $s.lawId
    appInsightsId    = "/subscriptions/$($s.subscriptionId)/resourceGroups/$($s.resourceGroup)/providers/microsoft.insights/components/$($s.appInsightsName)"
    appInsightsAppId = (& az monitor app-insights component show -g $s.resourceGroup -a $s.appInsightsName --query appId -o tsv 2>$null)
    modelProvider    = $ModelProvider
}
if ($GitHubRepo) { $setValues.githubRepo = $GitHubRepo }
$setValues.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Host "    $($_.Key) = $($_.Value)" }

Push-Location $templates
try {
    & (Join-Path $templates 'bin\ps\New-Agent.ps1') `
        -Recipe azmon-lawappinsights -NonInteractive -Set $setValues -Output $configDir
    if ($LASTEXITCODE -ne 0) { throw 'New-Agent.ps1 실패' }
} finally {
    Pop-Location
}
Write-Ok "설정 생성됨: $configDir"

# 레시피는 GitHub 저장소 커넥터를 기본 포함한다. 저장소를 지정하지 않으면
# 배포 중 브라우저 OAuth 승인을 4분간 기다리다 멈추므로 아예 제거한다.
# 배포 상관관계 분석에 저장소를 쓰려면 -GitHubRepo 로 넘기거나 포털에서 연결한다.
$reposDir = Join-Path $configDir 'config\repos'
if (-not $GitHubRepo -and (Test-Path $reposDir)) {
    Remove-Item $reposDir -Recurse -Force
    Write-Ok "GitHub 저장소 커넥터 제외 (포털에서 나중에 연결 가능)"
}

# 레시피의 응답 플랜 스펙에 있는 deepInvestigationEnabled 는 현재 데이터 플레인
# API(IncidentFilterView)가 받지 않는다. 그대로 두면 PUT 이 400으로 떨어지고
# 응답 플랜이 안 생겨 경보가 에이전트로 라우팅되지 않는다.
$filterDir = Join-Path $configDir 'automations\incident-filters'
if (Test-Path $filterDir) {
    foreach ($yaml in Get-ChildItem $filterDir -Filter '*.yaml') {
        $lines = Get-Content $yaml.FullName
        $kept = $lines | Where-Object { $_ -notmatch '^\s*deepInvestigationEnabled\s*:' }
        if ($kept.Count -ne $lines.Count) {
            Set-Content $yaml.FullName $kept -Encoding utf8
            Write-Ok "응답 플랜 $($yaml.BaseName): deepInvestigationEnabled 제거"
        }
    }
}

if ($WhatIf) {
    Write-Step "WhatIf — 배포는 건너뛴다"
    Write-Host "    검토 후 -WhatIf 없이 다시 실행한다."
    return
}

Write-Step "에이전트 배포 (3~5분)"
Push-Location $templates
try {
    & (Join-Path $templates 'bin\ps\Deploy-Agent.ps1') -InputPath $configDir
    if ($LASTEXITCODE -ne 0) { throw 'Deploy-Agent.ps1 실패' }
} finally {
    Pop-Location
}

Set-DemoState @{ agentName = $AgentName; agentResourceGroup = $AgentResourceGroup }

Write-Step "완화 권한 부여"
Write-Host "    레시피는 읽기 전용 역할만 붙인다. 트래픽 롤백과 방화벽 복구를" -ForegroundColor DarkGray
Write-Host "    하려면 다음을 이어서 실행한다." -ForegroundColor DarkGray
Write-Host ""
Write-Host "    pwsh .\scripts\01-grant-agent-access.ps1" -ForegroundColor Cyan
Write-Host ""
Write-Host "  에이전트 포털: https://sre.azure.com" -ForegroundColor Yellow
