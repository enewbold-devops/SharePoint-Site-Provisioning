[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunPath)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules/SiteProvisioning/SiteProvisioning.psm1') -Force
$run = (Resolve-Path -LiteralPath $RunPath).Path
$inspection = Test-ExportArtifacts -RunPath $run
# A fresh name preserves previous reports and all original run evidence.
$name = 'inspection-offline-{0}-{1}' -f (Get-Date -AsUTC -Format 'yyyyMMddTHHmmssZ'), ([guid]::NewGuid().ToString('N').Substring(0,8))
$jsonPath = Join-Path $run "$name.json"
$reportPath = Join-Path $run "$name.md"
Write-JsonFile -Path $jsonPath -Value $inspection
Write-ExportInspectionReport -Inspection $inspection -Path $reportPath
Write-Output "Inspection $($inspection.status): $($inspection.errorCount) error(s), $($inspection.warningCount) extraction warning(s). Report: $reportPath"
if ($inspection.errorCount -gt 0) { throw "Export artifact validation failed. See $jsonPath" }
