<#
.SYNOPSIS
    시나리오 2 — 주문 데이터베이스 연결 차단.
.DESCRIPTION
    PostgreSQL Flexible Server의 AllowAllAzureServices 방화벽 규칙을 삭제한다.
    Container App은 즉시 ORD-5030 오류를 남기고 /api/orders 가 503을 반환한다.
    Azure 활동 로그에 방화벽 규칙 삭제가 기록되므로, 에이전트가 "무엇이 바뀌었나"를
    추적해 원인을 짚어내는 시나리오가 성립한다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "방화벽 규칙 AllowAllAzureServices 삭제 ($($s.pgName))"
Invoke-Az @(
    'postgres', 'flexible-server', 'firewall-rule', 'delete',
    '-g', $s.resourceGroup, '-s', $s.pgName, '-n', 'AllowAllAzureServices', '--yes'
) | Out-Null
Write-Ok "삭제됨 — 애플리케이션에서 데이터베이스로 가는 경로가 끊겼다"

Write-Step "남은 방화벽 규칙"
az postgres flexible-server firewall-rule list -g $s.resourceGroup -s $s.pgName `
    --query "[].{name:name, start:startIpAddress, end:endIpAddress}" -o table

Write-Host ""
Write-Host "  대시보드: $($s.apiUrl)" -ForegroundColor Yellow
Write-Host "  5~7분 뒤 경보 alert-$($s.namePrefix)-orders-db-unreachable 가 발생한다." -ForegroundColor Cyan
Write-Host "  복구: scripts\restore-2-db-down.ps1" -ForegroundColor DarkGray
