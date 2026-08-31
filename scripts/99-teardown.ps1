<#
.SYNOPSIS
    데모 리소스를 전부 삭제한다.
.DESCRIPTION
    워크로드 리소스 그룹을 지운다. SRE Agent 자체는 별도 리소스 그룹에 있으므로
    -IncludeAgent 를 줄 때만 함께 지운다. 에이전트는 상시 과금이 있으니
    행사 뒤에는 반드시 정리한다.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$IncludeAgent,
    [switch]$Force
)

. (Join-Path $PSScriptRoot '_common.ps1')
$s = Get-DemoState

$targets = @($s.resourceGroup)
if ($IncludeAgent -and $s.agentResourceGroup) { $targets += $s.agentResourceGroup }

Write-Step "삭제 대상"
$targets | ForEach-Object { Write-Host "    $_" }

if (-not $Force) {
    $answer = Read-Host "정말 삭제하려면 DELETE 를 입력한다"
    if ($answer -ne 'DELETE') { Write-Host '취소됨'; return }
}

foreach ($t in $targets) {
    Write-Step "리소스 그룹 $t 삭제 요청"
    & az group delete -n $t --yes --no-wait
    Write-Ok '백그라운드에서 삭제 진행 중'
}

Remove-Item $StateFile -ErrorAction SilentlyContinue
Write-Ok "상태 파일 제거됨"
