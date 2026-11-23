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

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('pnp-orchestration-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempRoot
$context = [Microsoft.SharePoint.Client.ClientContext]::new('https://example.sharepoint.com/sites/source')
$mockNames = @('Connect-PnPOnline','Get-PnPWeb','Get-PnPSite','Get-PnPSubWeb','Get-PnPProperty','Get-PnPGroup','Get-PnPList','Get-PnPField','Get-PnPView','Get-PnPContentType','Get-PnPSiteTemplate','Get-PnPListItem','Read-Host')
try {
    # Real CSOM masks exercise empty, custom, full and unnamed high/low bits.
    foreach ($pair in @(@(0,0), @(1073741824,2049), @(4294967295,4294967295), @(305419896,2596069104))) {
        $permissions = [Microsoft.SharePoint.Client.BasePermissions]::new()
        $json = ConvertTo-Json -InputObject @{High=$pair[0];Low=$pair[1]} -Compress
        $permissions.FromJson([Microsoft.SharePoint.Client.JsonReader]::new([IO.StringReader]::new($json), $context))
        $snapshot = & $module { param($value) Convert-BasePermissions $value } $permissions
        Assert-True ($snapshot.high -eq $pair[0] -and $snapshot.low -eq $pair[1]) "Permission masks preserve High=$($pair[0]), Low=$($pair[1])"
    }
    $permissions = [Microsoft.SharePoint.Client.BasePermissions]::new()
    $permissions.Set([Microsoft.SharePoint.Client.PermissionKind]::ViewListItems)
    $permissions.Set([Microsoft.SharePoint.Client.PermissionKind]::ManageLists)
    $snapshot = & $module { param($value) Convert-BasePermissions $value } $permissions
    Assert-True (($snapshot.permissionKinds -join ',') -eq 'ViewListItems,ManageLists') 'Permission names contain assigned permissions without sentinel masks'

    $configuration = Read-JsonFile (Join-Path $designRoot 'config/environment.example.json')
    $configuration.source.siteCollectionUrl = $context.Url
    $configuration.source.tenantId = 'example.onmicrosoft.com'
    $configuration.source.entraClientId = 'd2719e00-7b9d-4538-b3fb-4207c196f122'
    Write-JsonFile (Join-Path $tempRoot 'config/environment.json') $configuration
    $configuration = Get-ProvisioningConfiguration -Path 'config/environment.json' -DesignRoot $tempRoot

    & $module {
        param($ctx, $basePermissions, $root)
        $script:testState = @{ context=$ctx; root=$root; mode='success'; reads=0; itemCount=2; answer='yes'; promptCount=0; answerQueue=$null; dataLists=@() }
        $script:testList = [pscustomobject]@{ Id=[guid]'550e8400-e29b-41d4-a716-446655440000'; Title='Fixture list'; BaseType='GenericList'; Hidden=$false; HasUniqueRoleAssignments=$false; ItemCount=2 }
        $script:testLists = @($script:testList)
        $script:testWeb = [pscustomobject]@{
            Id=[guid]'550e8400-e29b-41d4-a716-446655440001'; Url=$ctx.Url; Title='Fixture site'; ServerRelativeUrl='/sites/source'
            HasUniqueRoleAssignments=$true; RoleAssignments=@()
            RoleDefinitions=@([pscustomobject]@{ Id=7; Name='Custom'; Description='Fixture role'; RoleTypeKind='None'; BasePermissions=$basePermissions })
        }
        $script:testFields = @(
            foreach ($field in @(@('ID','Counter'), @('FSObjType','Integer'), @('Title','Text'), @('ContentTypeId','ContentTypeId'), @('ContentType','Computed'), @('Optional','Text'), @('Choices','MultiChoice'), @('Terms','TaxonomyFieldTypeMulti'), @('Coordinates','Geolocation'))) {
                [pscustomobject]@{ Id=[guid]::NewGuid(); InternalName=$field[0]; Title=$field[0]; TypeAsString=$field[1]; SchemaXml='<Field />' }
            }
            foreach ($i in 1..13) { [pscustomobject]@{ Id=[guid]::NewGuid(); InternalName="Lookup$i"; Title="Lookup$i"; TypeAsString='Lookup'; SchemaXml='<Field />' } }
        )

        # All network-facing commands are shadowed in this module only.
        function script:Connect-PnPOnline {
            [CmdletBinding()]param($Url,[switch]$Interactive,$ClientId,$Tenant,[switch]$ReturnConnection,$Connection)
            if ($Interactive) { $script:testState.promptCount=0; $script:testState.dataLists=@() }
            return [pscustomobject]@{Url=$Url}
        }
        function script:Get-PnPWeb { [CmdletBinding()]param($Connection,$Includes) return $script:testWeb }
        function script:Get-PnPSite { [CmdletBinding()]param($Connection,$Includes) return [pscustomobject]@{RootWeb=$script:testWeb} }
        function script:Get-PnPSubWeb { [CmdletBinding()]param([switch]$Recurse,$Connection,$Includes) }
        function script:Get-PnPProperty { [CmdletBinding()]param($ClientObject,$Property,$Connection) }
        function script:Get-PnPGroup { [CmdletBinding()]param($Connection,$Includes) }
        function script:Get-PnPList {
            [CmdletBinding()]param($Identity,$Connection,$Includes)
            if ($PSBoundParameters.ContainsKey('Identity')) { return $script:testLists | Where-Object { $_.Id -eq $Identity } }
            return $script:testLists
        }
        function script:Get-PnPField { [CmdletBinding()]param($List,$Connection) return $script:testFields }
        function script:Get-PnPView { [CmdletBinding()]param($List,$Connection) }
        function script:Get-PnPContentType { [CmdletBinding()]param($List,$Connection) }
        function script:Get-PnPSiteTemplate { [CmdletBinding()]param($Out,$Handlers,$Connection) [IO.File]::WriteAllText($Out, '<pnp:Provisioning xmlns:pnp="http://schemas.dev.office.com/PnP/2022/09/ProvisioningSchema" />') }
        function script:Read-Host {
            param($Prompt)
            $script:testState.promptCount++
            if ($null -ne $script:testState.answerQueue) {
                if ($script:testState.answerQueue.Count -eq 0) { throw 'Unexpected extra list confirmation.' }
                return $script:testState.answerQueue.Dequeue()
            }
            return $script:testState.answer
        }
        function script:Get-PnPListItem {
            [CmdletBinding()]
            param($List,[int]$Id,[string[]]$Fields,[int]$PageSize,[string[]]$Includes,[switch]$IncludeContentType,$Connection)
            $expectedPrompts = @($script:testLists | Where-Object BaseType -eq 'GenericList').Count
            if ($script:testState.promptCount -ne $expectedPrompts) { throw 'List records were read before all list confirmations finished.' }
            $script:testState.dataLists += $List.ToString()
            if (-not $PSBoundParameters.ContainsKey('Id')) {
                if (($Fields -join ',') -ne 'ID' -or $PageSize -ne 500) { throw 'Enumeration must page IDs explicitly.' }
                for ($i=1; $i -le $script:testState.itemCount; $i++) {
                    if ($script:testState.mode -eq 'duplicate-id' -and $i -eq 2) { [pscustomobject]@{ Id=1 }; return }
                    [pscustomobject]@{ Id=$i }
                    if ($script:testState.reads -ne $i) { throw 'Item enumeration was buffered before explicit field reads.' }
                    if ($script:testState.mode -eq 'page-error') { throw 'Simulated next-page read failure.' }
                }
                return
            }
            if ('ContentType' -in $Fields) { throw 'Invalid request.' }
            if ($PageSize -ne 0 -or $Fields.Count -ne ($script:testFields.Count - 1) -or 'Lookup13' -notin $Fields -or -not $IncludeContentType) { throw 'By Id must request all stored fields, including all 13 lookups, and load the ContentType property separately.' }
            $script:testState.reads++
            if ($script:testState.mode -eq 'item-read-error' -and $Id -eq 2) { throw 'Simulated SharePoint item request failure.' }
            if ($script:testState.mode -eq 'deleted' -and $Id -eq 2) { return }
            $values = @{
                '_ObjectType_'='SP.ListItem'; ID=$Id; FSObjType=0; Title=('Record ' + $Id + ('x' * 4096)); Optional=$null
                ContentTypeId=[ordered]@{'_ObjectType_'='SP.ContentTypeId';StringValue='0x01'}; Choices=@('First','Second')
                ContentType=[ordered]@{'_ObjectType_'='SP.ContentType';Name='Fixture content type';StringId='0x01'}
            }
            if ($Id -eq 2) { $values.Choices = @('Only') }
            if ($script:testState.mode -eq 'folder' -and $Id -eq 2) { $values.FSObjType=1 }
            $item = $script:testState.context.Web.Lists.GetById([guid]$List).GetItemById($Id)
            # Mirror actual PnP projection: -Fields ID does not load native Id.
            # Only an explicit -Includes Id supplies the separate CSOM property.
            $json = ConvertTo-Json -InputObject $values -Depth 10 -Compress
            if ('Id' -in $Includes) { $json = '{"Id":' + $Id + ',' + $json.Substring(1) }
            $item.FromJson([Microsoft.SharePoint.Client.JsonReader]::new([IO.StringReader]::new($json), $script:testState.context))
            $terms = [Microsoft.SharePoint.Client.Taxonomy.TaxonomyFieldValueCollection]::new($script:testState.context, '', $null)
            $terms.FromJson([Microsoft.SharePoint.Client.JsonReader]::new([IO.StringReader]::new('{"_Child_Items_":[{"_ObjectType_":"SP.Taxonomy.TaxonomyFieldValue","Label":"Fixture term","TermGuid":"550e8400-e29b-41d4-a716-446655440099","WssId":12}]}'), $script:testState.context))
            $item.FieldValues['Terms'] = $terms
            $item.FieldValues['Coordinates'] = [Microsoft.SharePoint.Client.FieldGeolocationValue]@{Latitude=35.5;Longitude=-78.5;Altitude=10;Measure=2}
            foreach ($i in 1..13) {
                $lookup = [Microsoft.SharePoint.Client.FieldLookupValue]::new()
                $lookup.FromJson([Microsoft.SharePoint.Client.JsonReader]::new([IO.StringReader]::new((ConvertTo-Json -InputObject @{LookupId=$i;LookupValue="Lookup $i"} -Compress)), $script:testState.context))
                $item.FieldValues["Lookup$i"] = $lookup
            }
            if ($script:testState.mode -eq 'missing' -and $Id -eq 2) { $null = $item.FieldValues.Remove('Lookup13') }
            if ($script:testState.mode -eq 'unsupported' -and $Id -eq 2) { $item.FieldValues['Optional'] = @{unexpected='complex'} }
            if ($script:testState.mode -eq 'mismatched-field-id' -and $Id -eq 2) { $item.FieldValues['ID'] = 999 }
            if ($script:testState.mode -eq 'missing-content-type' -and $Id -eq 2) {
                # Use an unloaded CSOM property object, independent of the
                # named content type cached by the successful fixtures.
                return [pscustomobject]@{
                    Id=$item.Id; FieldValues=$item.FieldValues
                    ContentType=$script:testState.context.Web.ContentTypes.GetById('0x0100' + [guid]::NewGuid().ToString('N'))
                }
            }
            return $item
        }
    } $context $permissions $tempRoot

    $manifestPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $manifest = Read-JsonFile $manifestPath
    $runPath = Split-Path -Parent $manifestPath
    $dataPath = Join-Path $runPath 'data/web-550e8400-e29b-41d4-a716-446655440001/550e8400-e29b-41d4-a716-446655440000'
    $roles = @(Read-JsonFile (Join-Path $runPath 'inventory/web-550e8400-e29b-41d4-a716-446655440001/roles.json'))
    $records = @(Get-Content -LiteralPath (Join-Path $dataPath 'items.jsonl') | ConvertFrom-Json -AsHashtable)
    $metadata = Read-JsonFile (Join-Path $dataPath 'export.json')
    Assert-True ($manifest.status -eq 'completed' -and $manifest.listData.status -eq 'exported' -and $manifest.inspection.status -eq 'passed' -and -not $manifest.deployment.ready) 'Verified export completes with deployment readiness reported separately'
    Assert-True ($roles[0].basePermissionsLow -eq 2049 -and $roles[0].permissionKinds.Count -eq 2) 'Orchestration serializes real CSOM permission masks and names'
    Assert-True ($records.Count -eq 2 -and $manifest.listData.exportedItemCount -eq 2 -and $manifest.listData.exportedListCount -eq 1) 'Manifest and streamed records have matching counts'
    Assert-True ($records[0].sourceItemId -eq 1 -and $records[1].sourceItemId -eq 2 -and $records[0].values.ID -eq $records[0].sourceItemId -and $records[1].values.ID -eq $records[1].sourceItemId) 'Explicit native Id loading preserves source item IDs alongside the indexed ID field'
    Assert-True ($records[0].values.ContentTypeId.kind -eq 'contentTypeId' -and $records[0].values.ContentTypeId.sourceId -eq '0x01') 'CSOM content type IDs retain their portable type and source ID'
    Assert-True ($records[0].values.ContentType -eq 'Fixture content type' -and 'ContentType' -notin $metadata.requestedFields -and 'ContentType' -in $metadata.expectedFields -and $metadata.propertyFields[0].sourceProperty -eq 'ContentType.Name') 'ContentType is exported through its supported property without an invalid field request'
    Assert-True ($records[0].values.Lookup13.sourceLookupId -eq 13) 'Fields beyond the lookup-column threshold survive export'
    Assert-True ($records[0].values.ContainsKey('Optional') -and $null -eq $records[0].values.Optional -and $records[0].values.Choices.Count -eq 2) 'Explicit nulls and multivalue fields survive record serialization'
    Assert-True ($records[1].values.Choices -is [array] -and $records[1].values.Choices.Count -eq 1) 'Single-value multichoice arrays retain their array shape'
    Assert-True ($records[0].values.Terms -is [array] -and $records[0].values.Terms.Count -eq 1 -and $records[0].values.Terms[0].kind -eq 'taxonomy' -and $records[0].values.Terms[0].sourceWssId -eq 12) 'Real CSOM taxonomy collections retain terms and array shape during complete export'
    Assert-True ($records[0].values.Coordinates.kind -eq 'geolocation' -and $records[0].values.Coordinates.longitude -eq -78.5 -and $records[0].values.Coordinates.altitude -eq 10) 'Real CSOM geolocation values survive complete export'
    Assert-True ($metadata.status -eq 'exported' -and $metadata.exportedCount -eq 2 -and -not (Test-Path -LiteralPath (Join-Path $dataPath 'items.partial.jsonl'))) 'Only complete data is published under items.jsonl'

    foreach ($case in @(
        @{mode='missing';pattern='missing requested fields: Lookup13';operation='validate-item-fields';itemId=2},
        @{mode='folder';pattern='contains folders';operation='validate-item-fields';itemId=2},
        @{mode='unsupported';pattern="item 2 field 'Optional'.*Unsupported";operation='serialize-item';itemId=2},
        @{mode='deleted';pattern='item 2 was not returned';operation='validate-item-fields';itemId=2},
        @{mode='page-error';pattern='next-page read failure';operation='enumerate-item-ids';itemId=$null},
        @{mode='item-read-error';pattern='SharePoint item request failure';operation='read-item-fields';itemId=2},
        @{mode='missing-content-type';pattern='missing ContentType.Name';operation='validate-item-fields';itemId=2},
        @{mode='mismatched-field-id';pattern='mismatched ID field';operation='validate-item-fields';itemId=2},
        @{mode='duplicate-id';pattern='duplicate item ID';operation='enumerate-item-ids';itemId=1}
    )) {
        & $module { param($mode) $script:testState.mode=$mode; $script:testState.reads=0 } $case.mode
        $configuration.paths.runRoot = 'runs-' + $case.mode
        $errorMessage = $null
        try { $null = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot } catch { $errorMessage=$_.Exception.Message }
        Assert-True ($null -ne $errorMessage -and $errorMessage -match $case.pattern) "Export fails explicitly for $($case.mode)"
        $failedManifestFile = @(Get-ChildItem -LiteralPath (Join-Path $tempRoot $configuration.paths.runRoot) -Filter manifest.json -Recurse)[0]
        $failedManifest = Read-JsonFile $failedManifestFile.FullName
        $failedData = Join-Path $failedManifestFile.DirectoryName 'data/web-550e8400-e29b-41d4-a716-446655440001/550e8400-e29b-41d4-a716-446655440000'
        $failedMetadata = Read-JsonFile (Join-Path $failedData 'export.json')
        Assert-True ($failedManifest.status -eq 'failed' -and $failedManifest.listData.status -eq 'failed' -and $failedMetadata.status -eq 'failed' -and $failedMetadata.exportedCount -eq 1) "Run and list record failure and partial counts for $($case.mode)"
        Assert-True ($failedMetadata.failure.operation -eq $case.operation -and $failedMetadata.failure.sourceItemId -eq $case.itemId -and $failedManifest.errors[0] -match 'Fixture list') "Failure identifies the list, operation and item for $($case.mode)"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $failedData 'items.jsonl')) -and (Test-Path -LiteralPath (Join-Path $failedData 'items.partial.jsonl'))) "Incomplete data remains visibly partial for $($case.mode)"
        $stream = [IO.File]::Open((Join-Path $failedData 'items.partial.jsonl'), 'Open', 'ReadWrite', 'None')
        $stream.Dispose()
        Assert-True $true "Writer is released after $($case.mode)"
    }

    & $module { $script:testState.mode='success'; $script:testState.reads=0; $script:testList.ItemCount=3 }
    $configuration.paths.runRoot = 'runs-source-count-changed'
    $changedPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $changed = Read-JsonFile $changedPath
    Assert-True ($changed.status -eq 'completed-with-warnings' -and $changed.inspection.warningCount -eq 1 -and $changed.warnings[0] -match 'SharePoint reported 3') 'A source count mismatch produces a specific extraction warning rather than a generic limitations label'

    & $module { $script:testState.mode='success'; $script:testState.reads=0; $script:testState.itemCount=0; $script:testList.ItemCount=0 }
    $configuration.paths.runRoot = 'runs-empty'
    $emptyManifestPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $emptyManifest = Read-JsonFile $emptyManifestPath
    $emptyData = @(Get-ChildItem -LiteralPath (Split-Path -Parent $emptyManifestPath) -Filter items.jsonl -Recurse)[0]
    Assert-True ($emptyManifest.listData.status -eq 'exported' -and $emptyManifest.listData.exportedItemCount -eq 0 -and $emptyData.Length -eq 0) 'Empty lists complete with an empty JSONL and zero count'

    & $module { $script:testState.answer='no'; $script:testState.reads=0 }
    $configuration.paths.runRoot = 'runs-declined'
    $declinedPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $declined = Read-JsonFile $declinedPath
    Assert-True ($declined.listData.status -eq 'declined' -and -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $declinedPath) 'data'))) 'Declining confirmation performs no list-data export'

    & $module {
        $script:testState.reads=0; $script:testState.itemCount=2
        $script:testState.answerQueue = [Collections.Generic.Queue[string]]::new()
        foreach ($answer in @('no','yes','')) { $script:testState.answerQueue.Enqueue($answer) }
        $script:testList.ItemCount=2
        $approvedList = $script:testList.PSObject.Copy()
        $approvedList.Id = [guid]'550e8400-e29b-41d4-a716-446655440002'
        $approvedList.Hidden = $true
        $blankList = $script:testList.PSObject.Copy()
        $blankList.Id = [guid]'550e8400-e29b-41d4-a716-446655440003'
        $blankList.Title = 'Blank answer list'
        $library = $script:testList.PSObject.Copy()
        $library.Id = [guid]'550e8400-e29b-41d4-a716-446655440004'
        $library.BaseType = 'DocumentLibrary'
        $library.Title = 'Documents'
        $script:testLists = @($script:testList,$approvedList,$blankList,$library)
    }
    $configuration.paths.runRoot = 'runs-mixed-answers'
    $mixedPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $mixed = Read-JsonFile $mixedPath
    $mixedRun = Split-Path -Parent $mixedPath
    $selection = Read-JsonFile (Join-Path $mixedRun 'list-data-selection.json')
    $approvedId = '550e8400-e29b-41d4-a716-446655440002'
    $dataFiles = @(Get-ChildItem -LiteralPath (Join-Path $mixedRun 'data') -Filter items.jsonl -Recurse)
    Assert-True ($mixed.listData.discoveredListCount -eq 3 -and (& $module { $script:testState.promptCount }) -eq 3) 'Every generic list, including hidden lists, receives its own prompt; libraries are excluded'
    Assert-True ($mixed.listData.selectedListCount -eq 1 -and $mixed.listData.exportedListCount -eq 1 -and $mixed.listData.exportedItemCount -eq 2 -and $dataFiles.Count -eq 1 -and $dataFiles[0].Directory.Name -eq $approvedId) 'No, Yes, Enter exports only the individually confirmed list, even with duplicate titles'
    Assert-True ($selection.lists.Count -eq 1 -and $selection.lists[0].listId -eq $approvedId -and ($selection.decisions.answer -join ',') -eq 'No,Yes,No') 'Run selection records all answers and only Yes lists enter the export plan'
    $requestedLists = @(& $module { $script:testState.dataLists | Sort-Object -Unique })
    Assert-True ($requestedLists.Count -eq 1 -and $requestedLists[0] -eq $approvedId) 'No declined list is read and all confirmations precede the first list-data read'

    $configuration.export.includeListItems = $false
    $configuration.paths.runRoot = 'runs-disabled'
    $disabledPath = Export-SiteCollection -Configuration $configuration -DesignRoot $tempRoot
    $disabled = Read-JsonFile $disabledPath
    $disabledSelection = @(Get-Content -LiteralPath (Join-Path $tempRoot 'config/list-data-allowlist.json') -Raw | ConvertFrom-Json -AsHashtable).lists
    Assert-True ($disabled.listData.status -eq 'disabled' -and (& $module { $script:testState.promptCount }) -eq 0 -and (& $module { $script:testState.dataLists.Count }) -eq 0 -and @($disabledSelection | Where-Object selected).Count -eq 0) 'Disabled item export asks no questions, reads no data and leaves every list unselected'
} finally {
    & $module {
        param($names)
        foreach ($name in $names) { Remove-Item -LiteralPath "Function:$name" -ErrorAction SilentlyContinue }
        Remove-Variable testState,testList,testLists,testWeb,testFields -Scope Script -ErrorAction SilentlyContinue
    } $mockNames
    $context.Dispose()
    $resolvedTemp = [IO.Path]::GetFullPath($tempRoot)
    $tempBoundary = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $resolvedTemp.StartsWith($tempBoundary, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $resolvedTemp) -notlike 'pnp-orchestration-test-*') { throw 'Refusing cleanup outside the test temporary directory.' }
    Remove-Item -LiteralPath $resolvedTemp -Recurse -Force
}
