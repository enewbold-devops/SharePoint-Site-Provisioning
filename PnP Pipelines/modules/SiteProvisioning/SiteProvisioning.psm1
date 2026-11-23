Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot 'ExportInspection.ps1')

function Resolve-DesignPath {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Path)
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    return [IO.Path]::GetFullPath((Join-Path $Root $Path))
}

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "File not found: $Path" }
    try { return Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
    catch { throw "Invalid JSON in ${Path}: $($_.Exception.Message)" }
}

function Write-JsonFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()]$Value)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $json = ConvertTo-Json -InputObject $Value -Depth 60
    [IO.File]::WriteAllText($Path, $json, [Text.UTF8Encoding]::new($false))
}

function Test-SiteEndpoint {
    param([Parameter(Mandatory)]$Endpoint, [Parameter(Mandatory)][string]$Name)
    foreach ($key in @('siteCollectionUrl', 'tenantId', 'entraClientId', 'authentication')) {
        if (-not $Endpoint.ContainsKey($key) -or -not $Endpoint[$key]) { throw "$Name.$key is required." }
    }
    $url = $null
    if (-not [uri]::TryCreate($Endpoint.siteCollectionUrl, [UriKind]::Absolute, [ref]$url) -or
        $url.Scheme -ne 'https' -or $url.Host -notmatch '\.sharepoint\.com$' -or
        $url.Query -or $url.Fragment -or $url.UserInfo) { throw "$Name.siteCollectionUrl must be an HTTPS SharePoint Online URL without query or credentials." }
    $parsed = [guid]::Empty
    if (-not [guid]::TryParse([string]$Endpoint.entraClientId, [ref]$parsed) -or $parsed -eq [guid]::Empty) { throw "$Name.entraClientId must be a nonempty GUID." }
    if ([string]$Endpoint.tenantId -match '[<>]' -or -not [string]$Endpoint.tenantId) { throw "$Name.tenantId must be configured." }
    if ($Endpoint.authentication.method -ne 'Interactive') { throw "$Name authentication: only Interactive is implemented." }
}

function Get-ProvisioningConfiguration {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$DesignRoot)
    $config = Read-JsonFile (Resolve-DesignPath $DesignRoot $Path)
    if ($config.schemaVersion -ne '2.0.0-proposed') { throw 'Unsupported configuration schemaVersion.' }
    Test-SiteEndpoint $config.source 'source'
    if (-not $config.export -or -not $config.paths.runRoot) { throw 'export and paths.runRoot are required.' }
    foreach ($key in @('includeSubwebs','includeHiddenListsInInventory','includeHiddenListsInTemplates','includeListItems','includeSiteGroups','inventoryUniqueListPermissions')) {
        if (-not $config.export.ContainsKey($key) -or $config.export[$key] -isnot [bool]) { throw "export.$key must be an explicit boolean." }
    }
    foreach ($key in @('includeHiddenListsInInventory','includeSiteGroups','inventoryUniqueListPermissions')) {
        if (-not $config.export[$key]) { throw "export.$key must be true in this implementation." }
    }
    if ($config.export.includeHiddenListsInTemplates) { throw 'export.includeHiddenListsInTemplates must be false in this implementation.' }
    foreach ($key in @('includeLibraryDocuments','includeListAttachments','includeListItemVersions','includePagesAndPageContents','includeFilesAndBrandingAssets','inventoryGroupMembership','inventoryItemAndFolderPermissions','experimentalProvisioningEngine')) {
        if ($config.export[$key] -ne $false) { throw "export.$key must be false in this implementation." }
    }
    if ($config.export.listDataSelection -ne 'DiscoveredAllowlist' -or -not $config.export.listDataAllowlistPath) { throw 'DiscoveredAllowlist and listDataAllowlistPath are required.' }
    return $config
}

function Get-ListDataAllowlist {
    param([Parameter(Mandatory)]$Configuration, [Parameter(Mandatory)][string]$DesignRoot)
    if (-not $Configuration.export.includeListItems) { return }
    $path = Resolve-DesignPath $DesignRoot $Configuration.export.listDataAllowlistPath
    $data = Read-JsonFile $path
    if ($data.schemaVersion -ne '1.0.0' -or $data.lists -isnot [array]) { throw 'Invalid list data allowlist schema.' }
    $seen = @{}
    foreach ($entry in $data.lists) {
        $id = [guid]::Empty
        if (-not [guid]::TryParse([string]$entry.listId, [ref]$id) -or $id -eq [guid]::Empty) { throw 'Each allowlist listId must be a nonempty GUID.' }
        $uri = $null
        if (-not [uri]::TryCreate([string]$entry.webUrl, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.Query -or $uri.Fragment) { throw 'Each allowlist webUrl must be an HTTPS URL without query or fragment.' }
        $key = "$($uri.AbsoluteUri.TrimEnd('/').ToLowerInvariant())|$($id.ToString())"
        if ($seen.ContainsKey($key)) { throw "Duplicate allowlist entry: $key" }
        if ($entry.ContainsKey('selected') -and $entry.selected -isnot [bool]) { throw "selected must be a boolean: $key" }
        $seen[$key] = $true
    }
    return @($data.lists)
}

function Get-ListDataExportPlan {
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Allowlist, [Parameter(Mandatory)][AllowEmptyCollection()][array]$Discovered)
    $catalogue = @{}
    foreach ($item in $Discovered) {
        $key = "$($item.webUrl.TrimEnd('/').ToLowerInvariant())|$(([guid]$item.listId).ToString())"
        $catalogue[$key] = $item
    }
    $selected = @()
    foreach ($entry in $Allowlist) {
        $key = "$($entry.webUrl.TrimEnd('/').ToLowerInvariant())|$(([guid]$entry.listId).ToString())"
        if (-not $catalogue.ContainsKey($key)) { throw "Allowlisted list was not discovered as a generic list in this run: $key" }
        if ($entry.ContainsKey('selected') -and $entry.selected) { $selected += $catalogue[$key] }
    }
    $itemCount = [long]0
    $columnCount = [long]0
    foreach ($item in $selected) { $itemCount += [long]$item.estimatedItems; $columnCount += [long]$item.estimatedColumns }
    return @{ lists=$selected; listCount=$selected.Count; estimatedItems=$itemCount; estimatedColumns=$columnCount; hiddenListCount=@($selected | Where-Object { $_.hidden }).Count }
}

function Confirm-ListDataExport {
    param([Parameter(Mandatory)]$Configuration, [Parameter(Mandatory)][string]$DesignRoot, [Parameter(Mandatory)][AllowEmptyCollection()][array]$Discovered)
    $allowlistPath = Resolve-DesignPath $DesignRoot $Configuration.export.listDataAllowlistPath
    $decisions = @()
    Write-Host "`nConfirm list data export for each discovered list. All answers are collected before any list records are exported."
    Write-Host 'Only Yes selects a list. No or Enter skips it. Document libraries are excluded.'
    Write-Host 'Counts are estimates; column totals include system/hidden fields, and item counts can include folders.'
    $index = 0
    foreach ($item in $Discovered) {
        $index++
        $marker = if ($item.hidden) { ' [hidden]' } else { '' }
        Write-Host ("`nList {0} of {1}: {2}{3}" -f $index, $Discovered.Count, $item.title, $marker)
        Write-Host ("  Web: {0} | List ID: {1}" -f $item.webUrl, $item.listId)
        Write-Host ("  Estimated items: {0} | Columns: {1}" -f $item.estimatedItems, $item.estimatedColumns)
        while ($true) {
            $answer = ([string](Read-Host "Export data from '$($item.title)'? [y/N]")).Trim()
            if ($answer -match '^(?i:y|yes|n|no)?$') { break }
            Write-Host 'Enter yes or no for this list.'
        }
        # Decisions come only from this run's prompts, never from saved flags.
        $decisionItem = @{} + $item
        $decisionItem.selected = $answer -match '^(?i:y|yes)$'
        $decisionItem.answer = if ($decisionItem.selected) { 'Yes' } else { 'No' }
        $decisionItem.answeredUtc = [DateTime]::UtcNow.ToString('o')
        $decisions += $decisionItem
    }
    $plan = Get-ListDataExportPlan -Allowlist $decisions -Discovered $decisions
    $reason = if ($plan.listCount -gt 0) { 'confirmed' } elseif ($Discovered.Count -eq 0) { 'empty-selection' } else { 'declined' }
    Write-JsonFile $allowlistPath @{ schemaVersion='1.0.0'; confirmedUtc=[DateTime]::UtcNow.ToString('o'); sourceUrl=$Configuration.source.siteCollectionUrl; confirmationMode='PerList'; lists=$decisions }
    Write-Host ("`nConfirmed Yes: {0} of {1} lists; estimated items: {2}; estimated columns: {3}." -f $plan.listCount, $Discovered.Count, $plan.estimatedItems, $plan.estimatedColumns)
    return @{ approved=($plan.listCount -gt 0); reason=$reason; plan=$plan; decisions=$decisions }
}

function Convert-PortableValue {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [Microsoft.SharePoint.Client.ContentTypeId]) {
        return @{ kind='contentTypeId'; sourceId=$Value.StringValue }
    }
    if ($Value -is [Microsoft.SharePoint.Client.FieldUserValue]) {
        return @{ kind='user'; sourceLookupId=$Value.LookupId; displayValue=$Value.LookupValue; email=$Value.Email }
    }
    if ($Value -is [Microsoft.SharePoint.Client.FieldLookupValue]) {
        return @{ kind='lookup'; sourceLookupId=$Value.LookupId; displayValue=$Value.LookupValue }
    }
    if ($Value -is [Microsoft.SharePoint.Client.FieldUrlValue]) {
        return @{ kind='url'; url=$Value.Url; description=$Value.Description }
    }
    if ($Value -is [Microsoft.SharePoint.Client.Taxonomy.TaxonomyFieldValue]) {
        return @{ kind='taxonomy'; termGuid=$Value.TermGuid; label=$Value.Label; sourceWssId=$Value.WssId }
    }
    if ($Value -is [Microsoft.SharePoint.Client.FieldGeolocationValue]) {
        return @{ kind='geolocation'; latitude=$Value.Latitude; longitude=$Value.Longitude; altitude=$Value.Altitude; measure=$Value.Measure }
    }
    if ($Value -is [array] -or $Value -is [Microsoft.SharePoint.Client.Taxonomy.TaxonomyFieldValueCollection]) {
        # Keep empty/single collections, nulls and nested arrays as data, rather
        # than allowing the success pipeline to flatten or discard them.
        $converted = [Collections.Generic.List[object]]::new()
        foreach ($element in $Value) { $converted.Add((Convert-PortableValue $element)) }
        return ,$converted.ToArray()
    }
    throw "Unsupported list item value type '$($Value.GetType().FullName)'; export cannot claim a complete record."
}

function Convert-BasePermissions {
    param([Parameter(Mandatory)][Microsoft.SharePoint.Client.BasePermissions]$Permissions)
    # CSOM exposes neither High nor Low. Probe each bit through the public API,
    # including bits without a PermissionKind name, to retain the complete masks.
    [uint32]$high = 0
    [uint32]$low = 0
    for ($bit = 0; $bit -lt 32; $bit++) {
        $mask = [uint32]1 -shl $bit
        if ($Permissions.HasPermissions($mask, 0)) { $high = $high -bor $mask }
        if ($Permissions.HasPermissions(0, $mask)) { $low = $low -bor $mask }
    }
    $names = @([Enum]::GetValues([Microsoft.SharePoint.Client.PermissionKind]) | Where-Object {
        $_ -notin @([Microsoft.SharePoint.Client.PermissionKind]::EmptyMask, [Microsoft.SharePoint.Client.PermissionKind]::FullMask) -and $Permissions.Has($_)
    } | ForEach-Object { $_.ToString() })
    return @{ high=$high; low=$low; permissionKinds=$names }
}

function Export-ListData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$List,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][array]$Fields,
        [Parameter(Mandatory)]$Connection,
        [Parameter(Mandatory)][string]$DataPath
    )
    $ErrorActionPreference = 'Stop'
    $fieldNames = @(@('ID','FSObjType') + @($Fields | ForEach-Object {
        if ([string]::IsNullOrWhiteSpace($_.internalName)) { throw 'Field manifest contains an empty internal name.' }
        $_.internalName
    }) | Sort-Object -Unique)
    # The built-in ContentType field is exposed through the ContentType object.
    # Loading it through the field indexer causes SharePoint's "Invalid request."
    # Use PnP's supported navigation-property load and keep its name in the row.
    $contentTypeFields = @($Fields | Where-Object { $_.internalName -eq 'ContentType' -and $_.typeAsString -eq 'Computed' } | ForEach-Object { $_.internalName })
    $requestFields = @($fieldNames | Where-Object { $_ -notin $contentTypeFields })
    $propertyFields = @($contentTypeFields | ForEach-Object { @{ internalName=$_; sourceProperty='ContentType.Name' } })
    $partialPath = Join-Path $DataPath 'items.partial.jsonl'
    $finalPath = Join-Path $DataPath 'items.jsonl'
    if ((Test-Path -LiteralPath $partialPath) -or (Test-Path -LiteralPath $finalPath)) { throw "List export output already exists: $DataPath" }
    $metadataPath = Join-Path $DataPath 'export.json'
    $metadata = @{
        schemaVersion='1.0.0'; status='in-progress'; sourceWebUrl=$Entry.webUrl; sourceListId=$Entry.listId; title=$List.Title
        exportedCount=[long]0; sourceReportedItemCount=$List.ItemCount; startedUtc=[DateTime]::UtcNow.ToString('o')
        retrievalMethod='PagedIdsThenExplicitFieldsById'; expectedFields=$fieldNames; requestedFields=$requestFields; propertyFields=$propertyFields
        exclusions=@('attachments','versions','folder hierarchy','item permissions')
    }
    Write-JsonFile $metadataPath $metadata
    $writer = $null
    $operation = 'open-data-file'
    $currentItemId = $null
    $seenItemIds = [Collections.Generic.HashSet[int]]::new()
    try {
        $writer = [IO.StreamWriter]::new($partialPath, $false, [Text.UTF8Encoding]::new($false))
        # Page only IDs. The By Id parameter set loads fields individually and
        # avoids CAML's lookup-column projection limit. Consume the pipeline as
        # it arrives; never collect the entire list in a PowerShell array.
        $operation = 'enumerate-item-ids'
        Get-PnPListItem -List $List.Id -Fields 'ID' -PageSize 500 -Connection $Connection -ErrorAction Stop | ForEach-Object {
            $itemId = $_.Id
            $currentItemId = $itemId
            if ($null -eq $itemId -or [int]$itemId -le 0 -or -not $seenItemIds.Add([int]$itemId)) { throw "Enumeration returned an invalid or duplicate item ID '$itemId'." }
            $operation = 'read-item-fields'
            # The indexed ID field does not load CSOM's separate Id property.
            # Request that property explicitly for identity validation and output.
            $item = Get-PnPListItem -List $List.Id -Id $itemId -Fields $requestFields -Includes Id -IncludeContentType:($contentTypeFields.Count -gt 0) -Connection $Connection -ErrorAction Stop
            $operation = 'validate-item-fields'
            if ($null -eq $item) { throw "List '$($Entry.listId)' item $itemId was not returned by its explicit field read." }
            if ($null -eq $item.Id -or $item.Id -ne $itemId) { throw "List '$($Entry.listId)' item $itemId was returned with a missing or mismatched Id property." }
            $missing = @($requestFields | Where-Object { -not $item.FieldValues.ContainsKey($_) })
            if ($missing.Count) { throw "List '$($Entry.listId)' item $itemId is missing requested fields: $($missing -join ', '). Export stopped; missing fields are not null values." }
            if ($null -eq $item.FieldValues['ID'] -or [int]$item.FieldValues['ID'] -ne $itemId) { throw "List '$($Entry.listId)' item $itemId was returned with a missing or mismatched ID field." }
            if ($contentTypeFields.Count -gt 0 -and ($null -eq $item.ContentType -or -not $item.ContentType.IsPropertyAvailable('Name'))) { throw "List '$($Entry.listId)' item $itemId is missing ContentType.Name." }
            if ($null -eq $item.FieldValues['FSObjType'] -or [int]$item.FieldValues['FSObjType'] -notin @(0,1)) { throw "List '$($Entry.listId)' item $itemId has an invalid FSObjType." }
            if ([int]$item.FieldValues['FSObjType'] -eq 1) { throw "List '$($List.Title)' contains folders; folder hierarchy export is not implemented." }
            $operation = 'serialize-item'
            $values = @{}
            foreach ($fieldKey in $fieldNames) {
                try {
                    if ($fieldKey -in $contentTypeFields) { $values[$fieldKey] = Convert-PortableValue $item.ContentType.Name }
                    else { $values[$fieldKey] = Convert-PortableValue $item.FieldValues[$fieldKey] }
                }
                catch { throw "List '$($Entry.listId)' item $itemId field '$fieldKey': $($_.Exception.Message)" }
            }
            $operation = 'write-item'
            $writer.WriteLine((ConvertTo-Json -InputObject @{ sourceItemId=$item.Id; values=$values } -Depth 40 -Compress))
            $metadata.exportedCount++
            $operation = 'enumerate-item-ids'
            $currentItemId = $null
        }
        $operation = 'finalize-data-file'
        $writer.Dispose()
        $writer = $null
        [IO.File]::Move($partialPath, $finalPath)
        $metadata.status = 'exported'
        $metadata.exportedUtc = [DateTime]::UtcNow.ToString('o')
    } catch {
        $metadata.status = 'failed'
        $metadata.failure = @{ operation=$operation; sourceItemId=$currentItemId; exceptionType=$_.Exception.GetType().FullName; errorId=$_.FullyQualifiedErrorId }
        $itemContext = if ($null -ne $currentItemId) { " for item $currentItemId" } else { '' }
        $metadata.error = "List '$($List.Title)' [$($Entry.listId)] failed during ${operation}${itemContext}: $($_.Exception.Message)"
        throw [InvalidOperationException]::new($metadata.error, $_.Exception)
    } finally {
        if ($null -ne $writer) { $writer.Dispose() }
        $metadata.completedUtc = [DateTime]::UtcNow.ToString('o')
        Write-JsonFile $metadataPath $metadata
    }
    return $metadata
}

function Get-SecuritySnapshot {
    param([Parameter(Mandatory)]$Object, [Parameter(Mandatory)]$Connection)
    $null = Get-PnPProperty -ClientObject $Object -Property HasUniqueRoleAssignments,RoleAssignments -Connection $Connection -ErrorAction Stop
    $assignments = @()
    foreach ($assignment in $Object.RoleAssignments) {
        $null = Get-PnPProperty -ClientObject $assignment -Property Member,RoleDefinitionBindings -Connection $Connection -ErrorAction Stop
        $roles = @($assignment.RoleDefinitionBindings | ForEach-Object { @{ id=$_.Id; name=$_.Name; roleTypeKind=[string]$_.RoleTypeKind } })
        $assignments += @{ principalId=$assignment.Member.Id; principalTitle=$assignment.Member.Title; principalType=[string]$assignment.Member.PrincipalType; loginName=$assignment.Member.LoginName; roles=$roles }
    }
    return @{ hasUniqueRoleAssignments=$Object.HasUniqueRoleAssignments; assignments=$assignments }
}

function Export-SiteCollection {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Configuration, [Parameter(Mandatory)][string]$DesignRoot)
    $ErrorActionPreference = 'Stop'
    Import-Module PnP.PowerShell -MinimumVersion 3.5.0 -ErrorAction Stop
    $runId = '{0}-{1}' -f (Get-Date -AsUTC -Format 'yyyyMMddTHHmmssZ'), ([guid]::NewGuid().ToString('N').Substring(0,8))
    $runPath = Join-Path (Resolve-DesignPath $DesignRoot $Configuration.paths.runRoot) $runId
    $null = New-Item -ItemType Directory -Path $runPath -ErrorAction Stop
    $manifestPath = Join-Path $runPath 'manifest.json'
    $manifest = @{ schemaVersion='1.0.0'; runId=$runId; status='running'; startedUtc=[DateTime]::UtcNow.ToString('o'); sourceUrl=$Configuration.source.siteCollectionUrl; powerShellVersion=$PSVersionTable.PSVersion.ToString(); pnpVersion=(Get-Module PnP.PowerShell).Version.ToString(); webs=@(); warnings=@(); errors=@() }
    Write-JsonFile $manifestPath $manifest
    try {
        $baseConnection = Connect-PnPOnline -Url $Configuration.source.siteCollectionUrl -Interactive -ClientId $Configuration.source.entraClientId -Tenant $Configuration.source.tenantId -ReturnConnection -ErrorAction Stop
        $root = Get-PnPWeb -Connection $baseConnection -Includes Id,Url,Title,ServerRelativeUrl -ErrorAction Stop
        $site = Get-PnPSite -Connection $baseConnection -Includes RootWeb -ErrorAction Stop
        $null = Get-PnPProperty -ClientObject $site.RootWeb -Property Url -Connection $baseConnection -ErrorAction Stop
        if ($root.Url.TrimEnd('/') -ine $site.RootWeb.Url.TrimEnd('/')) { throw 'The source URL must identify the site collection root web, not a subweb.' }
        $webs = @($root)
        if ($Configuration.export.includeSubwebs) { $webs += @(Get-PnPSubWeb -Recurse -Connection $baseConnection -Includes Id,Url,Title,ServerRelativeUrl -ErrorAction Stop) }
        $discoveredLists = @()
        foreach ($web in $webs) {
            $webId = $web.Id.ToString()
            $webKey = "web-$webId"
            $connection = if ($web.Url.TrimEnd('/') -eq $root.Url.TrimEnd('/')) { $baseConnection } else { Connect-PnPOnline -Url $web.Url -Connection $baseConnection -ReturnConnection -ErrorAction Stop }
            $currentWeb = Get-PnPWeb -Connection $connection -Includes Id,Url,Title,ServerRelativeUrl,HasUniqueRoleAssignments -ErrorAction Stop
            $webInfo = @{ id=$webId; url=$currentWeb.Url; title=$currentWeb.Title; serverRelativeUrl=$currentWeb.ServerRelativeUrl; security=(Get-SecuritySnapshot $currentWeb $connection) }
            Write-JsonFile (Join-Path $runPath "inventory/$webKey/web.json") $webInfo
            $groups = @(Get-PnPGroup -Connection $connection -Includes Id,Title,LoginName,Description -ErrorAction Stop | ForEach-Object { @{ id=$_.Id; title=$_.Title; loginName=$_.LoginName; description=$_.Description } })
            Write-JsonFile (Join-Path $runPath "inventory/$webKey/groups.json") $groups
            $null = Get-PnPProperty -ClientObject $currentWeb -Property RoleDefinitions -Connection $connection -ErrorAction Stop
            $roles = @($currentWeb.RoleDefinitions | ForEach-Object {
                $null = Get-PnPProperty -ClientObject $_ -Property Id,Name,Description,RoleTypeKind,BasePermissions -Connection $connection -ErrorAction Stop
                $permissions = Convert-BasePermissions $_.BasePermissions
                @{ id=$_.Id; name=$_.Name; description=$_.Description; roleTypeKind=[string]$_.RoleTypeKind; basePermissionsHigh=$permissions.high; basePermissionsLow=$permissions.low; permissionKinds=$permissions.permissionKinds }
            })
            Write-JsonFile (Join-Path $runPath "inventory/$webKey/roles.json") $roles
            $lists = @(Get-PnPList -Connection $connection -Includes Id,Title,BaseType,Hidden,HasUniqueRoleAssignments,ItemCount -ErrorAction Stop)
            $listInfo = @()
            foreach ($list in $lists) {
                $listId = $list.Id.ToString()
                $security = if ($Configuration.export.inventoryUniqueListPermissions -and $list.HasUniqueRoleAssignments) { Get-SecuritySnapshot $list $connection } else { @{ hasUniqueRoleAssignments=$list.HasUniqueRoleAssignments; assignments=@() } }
                $listInfo += @{ id=$listId; title=$list.Title; baseType=[string]$list.BaseType; hidden=$list.Hidden; itemCount=$list.ItemCount; security=$security }
                $fields = @(Get-PnPField -List $list.Id -Connection $connection -ErrorAction Stop | ForEach-Object { @{ id=$_.Id.ToString(); internalName=$_.InternalName; title=$_.Title; typeAsString=$_.TypeAsString; schemaXml=$_.SchemaXml } })
                Write-JsonFile (Join-Path $runPath "inventory/$webKey/lists/$listId-fields.json") $fields
                $views = @(Get-PnPView -List $list.Id -Connection $connection -ErrorAction Stop | ForEach-Object { @{ id=$_.Id.ToString(); title=$_.Title; serverRelativeUrl=$_.ServerRelativeUrl; viewQuery=$_.ViewQuery; rowLimit=$_.RowLimit } })
                Write-JsonFile (Join-Path $runPath "inventory/$webKey/lists/$listId-views.json") $views
                $contentTypes = @(Get-PnPContentType -List $list.Id -Connection $connection -ErrorAction Stop | ForEach-Object { @{ id=$_.Id.StringValue; name=$_.Name; group=$_.Group } })
                Write-JsonFile (Join-Path $runPath "inventory/$webKey/lists/$listId-content-types.json") $contentTypes
                if ([string]$list.BaseType -eq 'GenericList') {
                    $discoveredLists += @{ webUrl=$currentWeb.Url; webKey=$webKey; listId=$listId; title=$list.Title; hidden=$list.Hidden; estimatedItems=$list.ItemCount; estimatedColumns=$fields.Count; selected=$false }
                }
            }
            Write-JsonFile (Join-Path $runPath "inventory/$webKey/lists.json") $listInfo
            $templateDir = Join-Path $runPath "templates/$webKey"
            $null = New-Item -ItemType Directory -Path $templateDir -Force
            Get-PnPSiteTemplate -Out (Join-Path $templateDir 'template.xml') -Handlers Fields,ContentTypes,Lists -Connection $connection -ErrorAction Stop
            $manifest.webs += @{ id=$webId; key=$webKey; url=$currentWeb.Url; serverRelativeUrl=$currentWeb.ServerRelativeUrl; title=$currentWeb.Title }
            Write-JsonFile $manifestPath $manifest
        }
        $allowlistPath = Resolve-DesignPath $DesignRoot $Configuration.export.listDataAllowlistPath
        if (Test-Path -LiteralPath $allowlistPath -PathType Leaf) {
            Copy-Item -LiteralPath $allowlistPath -Destination (Join-Path $runPath 'previous-list-data-allowlist.json') -ErrorAction Stop
        }
        Write-JsonFile $allowlistPath @{ schemaVersion='1.0.0'; generatedUtc=[DateTime]::UtcNow.ToString('o'); sourceUrl=$root.Url; lists=$discoveredLists }
        $manifest.listData = @{ status='disabled'; discoveredListCount=$discoveredLists.Count; selectionFile=$allowlistPath }
        Write-JsonFile $manifestPath $manifest
        if ($Configuration.export.includeListItems) {
            $decision = Confirm-ListDataExport -Configuration $Configuration -DesignRoot $DesignRoot -Discovered $discoveredLists
            $manifest.listData.status = if ($decision.approved) { 'in-progress' } else { $decision.reason }
            $manifest.listData.selectedListCount = $decision.plan.listCount
            $manifest.listData.estimatedItems = $decision.plan.estimatedItems
            $manifest.listData.estimatedColumns = $decision.plan.estimatedColumns
            $manifest.listData.hiddenListCount = $decision.plan.hiddenListCount
            Write-JsonFile (Join-Path $runPath 'list-data-selection.json') @{ approved=$decision.approved; reason=$decision.reason; confirmationMode='PerList'; lists=$decision.plan.lists; decisions=$decision.decisions }
            Write-JsonFile $manifestPath $manifest
            if ($decision.approved) {
                $manifest.listData.exportedListCount = 0
                $manifest.listData.exportedItemCount = [long]0
                foreach ($entry in $decision.plan.lists) {
                    $connection = if ($entry.webUrl.TrimEnd('/') -ieq $root.Url.TrimEnd('/')) { $baseConnection } else { Connect-PnPOnline -Url $entry.webUrl -Connection $baseConnection -ReturnConnection -ErrorAction Stop }
                    $list = Get-PnPList -Identity ([guid]$entry.listId) -Includes Id,Title,BaseType,ItemCount -Connection $connection -ErrorAction Stop
                    if ([string]$list.BaseType -ne 'GenericList') { throw "Selected list '$($entry.title)' is not a generic list; export stopped." }
                    $dataPath = Join-Path $runPath "data/$($entry.webKey)/$($entry.listId)"
                    $null = New-Item -ItemType Directory -Path $dataPath -Force
                    Copy-Item -LiteralPath (Join-Path $runPath "inventory/$($entry.webKey)/lists/$($entry.listId)-fields.json") -Destination (Join-Path $dataPath 'fields.json')
                    $fields = @(Read-JsonFile (Join-Path $dataPath 'fields.json'))
                    $result = Export-ListData -List $list -Entry $entry -Fields $fields -Connection $connection -DataPath $dataPath
                    $manifest.listData.exportedListCount++
                    $manifest.listData.exportedItemCount += $result.exportedCount
                    Write-JsonFile $manifestPath $manifest
                }
                $manifest.listData.status = 'exported'
            }
        }
        # Audit the actual artifacts, including empty lists, before claiming
        # completion. Deployment readiness is separate from extraction status.
        Write-JsonFile $manifestPath $manifest
        $inspection = Test-ExportArtifacts -RunPath $runPath -AllowInProgress
        $inspectionPath = Join-Path $runPath 'inspection.json'
        Write-JsonFile $inspectionPath $inspection
        Write-ExportInspectionReport -Inspection $inspection -Path (Join-Path $runPath 'inspection.md')
        $manifest.inspection = @{ path='inspection.json'; status=$inspection.status; errorCount=$inspection.errorCount; warningCount=$inspection.warningCount }
        $manifest.deployment = @{ status='not-implemented'; ready=$false; notes=@('Source IDs, users, taxonomy and URLs require destination mapping.','Templates retain source security settings; review inspection.json before any future deployment.','Import, attachments, versions, documents, pages and item permissions are outside this exporter scope.') }
        $manifest.warnings = @($inspection.findings | Where-Object { $_.category -ne 'migration' -and $_.severity -eq 'warning' } | ForEach-Object message)
        if ($inspection.errorCount -gt 0) { throw "Artifact inspection failed with $($inspection.errorCount) error(s). See $inspectionPath" }
        $manifest.status = if ($inspection.warningCount -gt 0) { 'completed-with-warnings' } else { 'completed' }
    } catch {
        $manifest.status = 'failed'
        if ($manifest.ContainsKey('listData') -and $manifest.listData.status -eq 'in-progress') { $manifest.listData.status = 'failed' }
        $manifest.errors += $_.Exception.Message
        throw
    } finally {
        $manifest.completedUtc = [DateTime]::UtcNow.ToString('o')
        Write-JsonFile $manifestPath $manifest
    }
    return $manifestPath
}

Export-ModuleMember -Function Resolve-DesignPath,Read-JsonFile,Write-JsonFile,Get-ProvisioningConfiguration,Get-ListDataAllowlist,Get-ListDataExportPlan,Confirm-ListDataExport,Convert-PortableValue,Export-SiteCollection,Test-ExportArtifacts,Write-ExportInspectionReport
