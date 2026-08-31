<#
.SYNOPSIS
    시나리오 3 — 메모리 누수로 인한 OOM 재시작.
.DESCRIPTION
    /chaos/leak 을 켜서 초당 16MiB씩 컨테이너 밖 버퍼를 쌓는다.
    RSS가 1GiB 컨테이너 한계에 닿으면 런타임이 replica를 OOMKill 하고,
    RestartCount 경보가 발생한다. 60~90초면 첫 재시작이 일어난다.
#>
[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

Write-Step "메모리 누수 주입 시작"
$r = Invoke-RestMethod -Method Post -Uri "$($s.apiUrl)/chaos/leak?on=true" `
    -Headers @{ 'x-chaos-key' = $s.chaosKey }
Write-Ok ($r | ConvertTo-Json -Compress)

Write-Host ""
Write-Host "  대시보드에서 메모리 게이지가 올라간다: $($s.apiUrl)" -ForegroundColor Yellow
Write-Host "  60~90초 뒤 첫 OOM 재시작, 이어서 alert-$($s.namePrefix)-order-api-restarts 발생." -ForegroundColor Cyan
Write-Host "  복구: scripts\restore-3-memory-leak.ps1" -ForegroundColor DarkGray

Write-Step "메모리 추이 (30초간)"
1..10 | ForEach-Object {
    try {
        $st = Invoke-RestMethod -Uri "$($s.apiUrl)/api/status" -TimeoutSec 5
        Write-Host ("    rss={0,4} MB  heap={1,4} MB  uptime={2,4}s" -f $st.rssMb, $st.heapUsedMb, $st.uptimeSec)
    } catch {
        Write-Host "    응답 없음 — replica 재시작 중" -ForegroundColor Red
    }
    Start-Sleep -Seconds 3
}
