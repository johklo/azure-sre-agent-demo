# Shared settings for every script in this folder.
# Override any value with an environment variable of the same name before running.

$ErrorActionPreference = 'Stop'

$script:Cfg = [ordered]@{
    ResourceGroup = $env:SRE_DEMO_RG      ? $env:SRE_DEMO_RG      : 'rg-sreagent-demo'
    Location      = $env:SRE_DEMO_LOCATION ? $env:SRE_DEMO_LOCATION : 'koreacentral'
    NamePrefix    = $env:SRE_DEMO_PREFIX   ? $env:SRE_DEMO_PREFIX   : 'sredemo'
    AgentRG       = $env:SRE_AGENT_RG      ? $env:SRE_AGENT_RG      : 'rg-sreagent-agent'
    AgentName     = $env:SRE_AGENT_NAME    ? $env:SRE_AGENT_NAME    : 'contoso-sre-agent'
    ApiApp        = 'ca-order-api'
    LoadGenApp    = 'ca-loadgen'
}

$script:Root      = Split-Path -Parent $PSScriptRoot
$script:StateFile = Join-Path $script:Root '.demo-state.json'

function Get-DemoState {
    if (-not (Test-Path $script:StateFile)) {
        throw "데모 상태 파일이 없다: $script:StateFile — scripts\00-deploy.ps1 을 먼저 실행한다."
    }
    Get-Content $script:StateFile -Raw | ConvertFrom-Json
}

function Set-DemoState {
    param([hashtable]$Values)
    $existing = @{}
    if (Test-Path $script:StateFile) {
        (Get-Content $script:StateFile -Raw | ConvertFrom-Json).PSObject.Properties |
            ForEach-Object { $existing[$_.Name] = $_.Value }
    }
    foreach ($k in $Values.Keys) { $existing[$k] = $Values[$k] }
    $existing | ConvertTo-Json -Depth 6 | Set-Content -Path $script:StateFile -Encoding utf8
}

function Get-FiredAlert {
    # Azure Monitor 경보를 조회해 데모 리소스 그룹 것만 남긴다.
    # az.cmd 는 배치 파일이라 URL 의 & 가 cmd 에게 먹힌다. 큰따옴표를 한 겹 더
    # 씌워야 쿼리 문자열이 온전히 전달된다.
    param([string]$SubscriptionId, [string]$ResourceGroup, [string]$TimeRange = '1h')
    $url = 'https://management.azure.com/subscriptions/' + $SubscriptionId +
           '/providers/Microsoft.AlertsManagement/alerts?api-version=2019-05-05-preview' +
           '&timeRange=' + $TimeRange
    $raw = & az rest --method get --url "`"$url`"" -o json 2>$null
    if (-not $raw) { return @() }
    ($raw | ConvertFrom-Json).value |
        Where-Object { $_.properties.essentials.targetResourceGroup -eq $ResourceGroup }
}

function Close-FiredAlert {
    param([string]$AlertId)
    $guid = $AlertId.Split('/')[-1]
    $sub = $AlertId.Split('/')[2]
    $url = 'https://management.azure.com/subscriptions/' + $sub +
           '/providers/Microsoft.AlertsManagement/alerts/' + $guid +
           '/changestate?api-version=2019-05-05-preview&newState=Closed'
    & az rest --method post --url "`"$url`"" -o none 2>$null
    return ($LASTEXITCODE -eq 0)
}

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "    $Message" -ForegroundColor Green
}

function Invoke-Az {
    # Takes a single array so PowerShell never tries to bind az flags such as
    # -p or -o to its own common parameters. stderr is captured separately so
    # az warnings never contaminate JSON on stdout.
    param([Parameter(Mandatory, Position = 0)][string[]]$Arguments)
    $errFile = [System.IO.Path]::GetTempFileName()
    try {
        $out = & az @Arguments 2> $errFile
        if ($LASTEXITCODE -ne 0) {
            $stderr = Get-Content $errFile -Raw
            throw "az $($Arguments -join ' ') 실패:`n$stderr"
        }
        return $out
    } finally {
        Remove-Item $errFile -ErrorAction SilentlyContinue
    }
}
