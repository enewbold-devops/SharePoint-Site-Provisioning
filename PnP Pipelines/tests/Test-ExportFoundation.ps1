Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$pipelineRoot = Split-Path -Parent $PSScriptRoot
$designRoot = Split-Path -Parent $pipelineRoot
Import-Module PnP.PowerShell -MinimumVersion 3.5.0
$module = Import-Module (Join-Path $pipelineRoot 'modules/SiteProvisioning/SiteProvisioning.psm1') -Force -PassThru

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    Write-Host "PASS: $Message"
}
function Assert-Throws([scriptblock]$Action, [string]$Pattern, [string]$Message) {
    $caught = $null
    try { & $Action } catch { $caught = $_.Exception.Message }
    Assert-True ($null -ne $caught -and $caught -match $Pattern) $Message
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('pnp-foundation-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot
try {
    $example = Read-JsonFile (Join-Path $designRoot 'config/environment.example.json')
    $example.source.siteCollectionUrl = 'https://example.sharepoint.com/sites/source'
    $example.source.entraClientId = 'd2719e00-7b9d-4538-b3fb-4207c196f122'
    $example.source.tenantId = 'example.onmicrosoft.com'
    $example.export.listDataAllowlistPath = 'allowlist.json'
    Write-JsonFile (Join-Path $tempRoot 'environment.json') $example
    $loaded = Get-ProvisioningConfiguration -Path 'environment.json' -DesignRoot $tempRoot
    Assert-True ($loaded.source.siteCollectionUrl -eq $example.source.siteCollectionUrl) 'Loads valid source configuration'
    Write-JsonFile (Join-Path $tempRoot 'empty.json') @()
    Assert-True ((Get-Content -Raw (Join-Path $tempRoot 'empty.json')).Trim() -eq '[]') 'Writes empty inventory collections'

    Assert-Throws { Get-ListDataAllowlist $loaded $tempRoot } 'File not found' 'Missing allowlist fails closed'
    Write-JsonFile (Join-Path $tempRoot 'allowlist.json') @{ schemaVersion='1.0.0'; lists=@() }
    $empty = @(Get-ListDataAllowlist $loaded $tempRoot)
    Assert-True ($empty.Count -eq 0) 'Empty allowlist exports no lists'
    $discovered = @(
        @{ webUrl='https://example.sharepoint.com/sites/source'; listId='550e8400-e29b-41d4-a716-446655440000'; title='Projects'; hidden=$false; estimatedItems=12; estimatedColumns=8 },
        @{ webUrl='https://example.sharepoint.com/sites/source'; listId='550e8400-e29b-41d4-a716-446655440001'; title='Hidden'; hidden=$true; estimatedItems=3; estimatedColumns=4 }
    )
    $selection = @(
        @{ webUrl=$discovered[0].webUrl; listId=$discovered[0].listId; selected=$true },
        @{ webUrl=$discovered[1].webUrl; listId=$discovered[1].listId; selected=$false }
    )
    $plan = Get-ListDataExportPlan -Allowlist $selection -Discovered $discovered
    Assert-True ($plan.listCount -eq 1 -and $plan.estimatedItems -eq 12 -and $plan.estimatedColumns -eq 8) 'Selection and totals use discovered metadata'
    $selection[1].selected = $true
    $plan = Get-ListDataExportPlan -Allowlist $selection -Discovered $discovered
    Assert-True ($plan.listCount -eq 2 -and $plan.estimatedItems -eq 15 -and $plan.estimatedColumns -eq 12 -and $plan.hiddenListCount -eq 1) 'Hidden list and totals are included in selection'
    $selection[0].listId = '550e8400-e29b-41d4-a716-446655440002'
    Assert-Throws { Get-ListDataExportPlan -Allowlist $selection -Discovered $discovered } 'not discovered' 'Unknown list or library cannot be selected'
    $selection[0].listId = $discovered[0].listId
    Write-JsonFile (Join-Path $tempRoot 'allowlist.json') @{ schemaVersion='1.0.0'; lists=$selection }
    foreach ($case in @(
        @{name='No for every list'; answers=@('no','N'); indexes=@(); prompts=2},
        @{name='Yes for every list'; answers=@('yes','Y'); indexes=@(0,1); prompts=2},
        @{name='Yes then No'; answers=@('yes','no'); indexes=@(0); prompts=2},
        @{name='No then Yes for hidden list'; answers=@('no','YES'); indexes=@(1); prompts=2},
        @{name='Enter defaults to No'; answers=@('','  '); indexes=@(); prompts=2},
        @{name='Invalid answers repeat the current list'; answers=@('all',' yes ','maybe','n'); indexes=@(0); prompts=4}
    )) {
        & $module {
            param($answers)
            $script:selectionAnswers = [Collections.Generic.Queue[string]]::new()
            foreach ($answer in $answers) { $script:selectionAnswers.Enqueue($answer) }
            $script:selectionPrompts = [Collections.Generic.List[string]]::new()
            function script:Read-Host {
                param([string]$Prompt)
                $script:selectionPrompts.Add($Prompt)
                if ($script:selectionAnswers.Count -eq 0) { throw 'Unexpected extra confirmation prompt.' }
                return $script:selectionAnswers.Dequeue()
            }
        } $case.answers
        $decision = Confirm-ListDataExport -Configuration $loaded -DesignRoot $tempRoot -Discovered $discovered
        $expectedIds = @($case.indexes | ForEach-Object { $discovered[$_].listId })
        $actualIds = @($decision.plan.lists | ForEach-Object { $_.listId })
        Assert-True (($actualIds -join ',') -eq ($expectedIds -join ',') -and $decision.approved -eq ($expectedIds.Count -gt 0)) "$($case.name): only individual Yes answers select lists"
        $prompts = & $module { return ,$script:selectionPrompts.ToArray() }
        Assert-True ($prompts.Count -eq $case.prompts -and $prompts[0] -match 'Projects' -and $prompts[-1] -match 'Hidden') "$($case.name): each list is prompted in order"
        $saved = @(Get-ListDataAllowlist $loaded $tempRoot)
        Assert-True ($saved.Count -eq 2 -and @($saved | Where-Object selected).Count -eq $expectedIds.Count -and $decision.decisions.Count -eq 2) "$($case.name): both Yes and No decisions are saved"
        if ($case.prompts -eq 4) {
            Assert-True ($prompts[0] -eq $prompts[1] -and $prompts[2] -eq $prompts[3]) 'Invalid input cannot skip a list or approve all lists'
        }
    }
    $decision = Confirm-ListDataExport -Configuration $loaded -DesignRoot $tempRoot -Discovered @()
    Assert-True (-not $decision.approved -and $decision.reason -eq 'empty-selection' -and $decision.decisions.Count -eq 0) 'No discovered lists requires no prompts and exports no records'
    $unconfirmed = @(@{ webUrl=$discovered[0].webUrl; listId=$discovered[0].listId })
    $unconfirmedPlan = Get-ListDataExportPlan -Allowlist $unconfirmed -Discovered $discovered
    Assert-True ($unconfirmedPlan.listCount -eq 0) 'A missing selected flag never implicitly selects a list'
    $entry = @{ webUrl='https://example.sharepoint.com/sites/source'; listId='550e8400-e29b-41d4-a716-446655440000' }
    Write-JsonFile (Join-Path $tempRoot 'allowlist.json') @{ schemaVersion='1.0.0'; lists=@($entry,$entry) }
    Assert-Throws { Get-ListDataAllowlist $loaded $tempRoot } 'Duplicate' 'Duplicate list selection is rejected'
    $entry.listId = '00000000-0000-0000-0000-000000000000'
    Write-JsonFile (Join-Path $tempRoot 'allowlist.json') @{ schemaVersion='1.0.0'; lists=@($entry) }
    Assert-Throws { Get-ListDataAllowlist $loaded $tempRoot } 'nonempty GUID' 'Empty list ID is rejected'

    $example.export.includeLibraryDocuments = $true
    Write-JsonFile (Join-Path $tempRoot 'environment.json') $example
    Assert-Throws { Get-ProvisioningConfiguration -Path 'environment.json' -DesignRoot $tempRoot } 'includeLibraryDocuments' 'Document export cannot be enabled'
    Assert-True ((Convert-PortableValue 'example') -eq 'example') 'String field value is preserved'
    $array = Convert-PortableValue @('a','b')
    Assert-True ($array.Count -eq 2 -and $array[1] -eq 'b') 'Array field value is preserved'
    Assert-Throws { Convert-PortableValue @{ unexpected='complex' } } 'Unsupported list item value type' 'Unknown complex field values fail explicitly'
} finally {
    & $module {
        Remove-Item Function:Read-Host -ErrorAction SilentlyContinue
        Remove-Variable selectionAnswers,selectionPrompts -Scope Script -ErrorAction SilentlyContinue
    }
    $resolvedTemp = [IO.Path]::GetFullPath($tempRoot)
    $tempBoundary = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $resolvedTemp.StartsWith($tempBoundary, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $resolvedTemp) -notlike 'pnp-foundation-test-*') { throw 'Refusing cleanup outside the test temporary directory.' }
    Remove-Item -LiteralPath $resolvedTemp -Recurse -Force
}
