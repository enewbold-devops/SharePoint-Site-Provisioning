[CmdletBinding()]
param([string]$ConfigurationPath = 'config/environment.json')

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$designRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $PSScriptRoot 'modules/SiteProvisioning/SiteProvisioning.psm1') -Force
$configuration = Get-ProvisioningConfiguration -Path $ConfigurationPath -DesignRoot $designRoot
$manifest = Export-SiteCollection -Configuration $configuration -DesignRoot $designRoot
$result = Read-JsonFile $manifest
Write-Output "Export $($result.status). Manifest: $manifest"
Write-Output "Artifact inspection: $(Join-Path (Split-Path -Parent $manifest) 'inspection.md')"
