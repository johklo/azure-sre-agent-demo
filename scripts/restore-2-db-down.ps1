<#
.SYNOPSIS
    시나리오 2 복구 — PostgreSQL 방화벽 규칙을 되돌린다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "방화벽 규칙 AllowAllAzureServices 재생성"
Invoke-Az @(
    'postgres', 'flexible-server', 'firewall-rule', 'create',
    '-g', $s.resourceGroup, '-s', $s.pgName, '-n', 'AllowAllAzureServices',
    '--start-ip-address', '0.0.0.0', '--end-ip-address', '0.0.0.0', '-o', 'none'
) | Out-Null
Write-Ok "복구 완료 — 30초 안에 /api/orders 가 200으로 돌아온다"

az postgres flexible-server firewall-rule list -g $s.resourceGroup -s $s.pgName `
    --query "[].{name:name, start:startIpAddress, end:endIpAddress}" -o table
