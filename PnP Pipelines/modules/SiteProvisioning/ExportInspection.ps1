# Offline artifact inspection. No PnP commands or authentication are used here.
function Read-ExportXml {
    param([Parameter(Mandatory)][string]$Text)
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($Text), $settings)
    try {
        $document = [Xml.XmlDocument]::new()
        $document.XmlResolver = $null
        $document.Load($reader)
        return ,$document
    } finally { $reader.Dispose() }
}

function Get-ExportFieldProfile {
    param([Parameter(Mandatory)]$Field)
    $xml = Read-ExportXml $Field.schemaXml
    if ($xml.DocumentElement.LocalName -ne 'Field') { throw "Invalid field schema for '$($Field.internalName)'." }
    $node = $xml.DocumentElement
    $type = [string]$Field.typeAsString
    $knownTypes = @('Text','Note','HTML','Boolean','Integer','Counter','Number','Currency','DateTime','Guid','Choice','MultiChoice','Computed','Calculated','ContentTypeId','Lookup','LookupMulti','User','UserMulti','URL','Attachments','File','ModStat','AllDayEvent','Recurrence','CrossProjectLink','TaxonomyFieldType','TaxonomyFieldTypeMulti','Geolocation','Location','Thumbnail')
    $notes = [Collections.Generic.List[string]]::new()
    $method = 'explicit-field-value'
    if ($Field.internalName -eq 'ContentType' -and $type -eq 'Computed') { $method='ContentType.Name' }
    if ($type -in @('Computed','Calculated')) { $notes.Add('Current result is preserved; computed/calculated values are not writable destination values.') }
    if ($type -in @('User','UserMulti')) { $notes.Add('Source principal ID, display value and email are retained; destination identity mapping is required.') }
    if ($type -like 'TaxonomyFieldType*') { $notes.Add('Term GUIDs, labels and source WssIds are retained; term store definitions and destination WssId mapping are separate.') }
    if ($type -in @('Location','Thumbnail')) { $notes.Add('CSOM string payload is preserved verbatim; embedded asset references are not downloaded or rewritten.') }
    if ($type -in @('URL','File','HTML') -or $node.GetAttribute('RichText') -eq 'TRUE') { $notes.Add('Referenced content and URLs are retained as values; linked files and images are not downloaded.') }
    if ($type -eq 'Attachments') { $notes.Add('Only the attachment-present flag is exported, not attachment files.') }
    # Docs/StorageMetrics and AppPrincipals are SharePoint backing tables,
    # not missing business lists. Do not treat their IDs as item references.
    $systemLookup = $node.GetAttribute('SourceID') -eq 'http://schemas.microsoft.com/sharepoint/v3' -and $node.GetAttribute('List') -in @('Docs','AppPrincipals','UserInfo')
    if ($systemLookup) { $notes.Add('Built-in backing-table projection; preserve its returned value without treating it as a business-list dependency.') }
    if ($node.GetAttribute('AppendOnly') -eq 'TRUE') { $notes.Add('Only the returned current note value is exported; historical appended text requires version extraction.') }
    $taxonomy = @{}
    foreach ($property in $node.SelectNodes('./Customization/ArrayOfProperty/Property')) {
        $nameNode = $property.SelectSingleNode('Name')
        $valueNode = $property.SelectSingleNode('Value')
        if ($null -ne $nameNode -and $nameNode.InnerText -in @('SspId','TermSetId','AnchorId','TextField') -and $null -ne $valueNode) { $taxonomy[$nameNode.InnerText]=$valueNode.InnerText }
    }
    return @{
        internalName=$Field.internalName; type=$type; knownType=($type -in $knownTypes); method=$method
        hidden=($node.GetAttribute('Hidden') -eq 'TRUE'); readOnly=($node.GetAttribute('ReadOnly') -eq 'TRUE' -or $node.GetAttribute('ReadOnlyEnforced') -eq 'TRUE')
        required=($node.GetAttribute('Required') -eq 'TRUE'); fromBaseType=($node.GetAttribute('FromBaseType') -eq 'TRUE')
        appendOnly=($node.GetAttribute('AppendOnly') -eq 'TRUE'); multivalue=($node.GetAttribute('Mult') -eq 'TRUE' -or $type -in @('MultiChoice','LookupMulti','UserMulti','TaxonomyFieldTypeMulti'))
        lookupList=$node.GetAttribute('List'); systemLookup=$systemLookup; lookupWebId=$node.GetAttribute('WebId'); showField=$node.GetAttribute('ShowField'); primaryField=$node.GetAttribute('FieldRef')
        taxonomy=$taxonomy; notes=$notes.ToArray()
    }
}

function Test-ExportArtifacts {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RunPath, [switch]$AllowInProgress)
    $ErrorActionPreference = 'Stop'
    $run = (Resolve-Path -LiteralPath $RunPath).Path
    $manifest = Read-JsonFile (Join-Path $run 'manifest.json')
    $findings = [Collections.Generic.List[object]]::new()
    function Add-Finding($Severity, $Category, $Code, $Message, $ListId='', $Field='') {
        $findings.Add(@{ severity=$Severity; category=$Category; code=$Code; message=$Message; listId=$ListId; field=$Field })
    }
    if ($manifest.status -eq 'failed' -or ($manifest.status -eq 'running' -and -not $AllowInProgress)) {
        Add-Finding error integrity run-incomplete "Source manifest status is '$($manifest.status)'; this is not a completed export."
    }
    $selectionPath = Join-Path $run 'list-data-selection.json'
    $selected = @{}
    if (Test-Path -LiteralPath $selectionPath) {
        $selection = Read-JsonFile $selectionPath
        if ($selection.lists.Count -gt 0 -and ($selection['confirmationMode'] -ne 'PerList' -or $selection['approved'] -ne $true -or $selection['decisions'] -isnot [array])) {
            Add-Finding error integrity selection-evidence 'Selected data lacks the required approved per-list confirmation evidence.'
        }
        foreach ($entry in $selection.lists) {
            $id = ([guid]$entry.listId).ToString()
            $key = "$($entry.webKey)/$id"
            if ($selected.ContainsKey($key)) { Add-Finding error integrity duplicate-selection "Duplicate selected list $id." $id }
            $selected[$key]=$entry
            if ($selection.ContainsKey('decisions') -and @($selection.decisions | Where-Object { $_.listId -eq $id -and $_.webKey -eq $entry.webKey -and $_.selected -eq $true -and $_.answer -eq 'Yes' }).Count -ne 1) {
                Add-Finding error integrity unconfirmed-selection "List $id has no unique Yes confirmation." $id
            }
        }
    } elseif ($manifest.listData.status -ne 'disabled') { Add-Finding error integrity missing-selection 'The run selection file is missing.' }
    $catalogue = @{}
    $templates = [Collections.Generic.List[object]]::new()
    foreach ($web in $manifest.webs) {
        $webId = ([guid]$web.id).ToString()
        if ($web.key -ne "web-$webId") { throw 'Invalid web artifact key.' }
        $webLists = @(Read-JsonFile (Join-Path $run "inventory/$($web.key)/lists.json"))
        foreach ($list in $webLists) {
            $id = ([guid]$list.id).ToString()
            $key = "$($web.key)/$id"
            $profiles = @(foreach ($field in @(Read-JsonFile (Join-Path $run "inventory/$($web.key)/lists/$id-fields.json"))) { Get-ExportFieldProfile $field })
            $catalogue[$key] = @{
                key=$key; webId=$webId; webUrl=$web.url; listId=$id; title=$list.title; baseType=$list.baseType; selected=$selected.ContainsKey($key)
                fieldCount=$profiles.Count; fieldTypes=@($profiles | Group-Object type | Sort-Object Name | ForEach-Object { @{type=$_.Name;count=$_.Count} })
                fields=$profiles; rowCount=[long]0; fieldValuesChecked=[long]0; itemIds=[Collections.Generic.HashSet[int]]::new(); lookupReferences=@{}
            }
        }
        $templatePath = Join-Path $run "templates/$($web.key)/template.xml"
        try {
            $xml = Read-ExportXml ([IO.File]::ReadAllText($templatePath))
            if ($xml.DocumentElement.LocalName -ne 'Provisioning' -or $xml.DocumentElement.NamespaceURI -notlike 'http://schemas.dev.office.com/PnP/*') { throw 'Unrecognized PnP template root or namespace.' }
            $template = @{ webId=$webId; listCount=$xml.SelectNodes("//*[local-name()='ListInstance']").Count; securityNodeCount=$xml.SelectNodes("//*[local-name()='Security' or local-name()='SiteSecurity']").Count; dataRowCount=$xml.SelectNodes("//*[local-name()='DataRow']").Count; fileCount=$xml.SelectNodes("//*[local-name()='File']").Count }
            $templates.Add($template)
            if ($template.securityNodeCount -gt 0) { Add-Finding warning migration template-security "Template for web $webId includes $($template.securityNodeCount) security node(s); review before any destination apply." }
            if ($template.dataRowCount -gt 0 -or $template.fileCount -gt 0) { Add-Finding error integrity unexpected-template-content "Template for web $webId includes rows or files outside the separately confirmed data export." }
        } catch { Add-Finding error integrity invalid-template "Template for web ${webId}: $($_.Exception.Message)" }
    }
    foreach ($key in $selected.Keys) {
        if (-not $catalogue.ContainsKey($key)) { Add-Finding error integrity undiscovered-selection "Selected list '$key' is absent from inventory."; continue }
        $summary = $catalogue[$key]
        $id = $summary.listId
        if ($summary.baseType -ne 'GenericList') { Add-Finding error integrity unsupported-list "Selected list $id is not a generic list." $id }
        $dataPath = Join-Path $run "data/$key"
        try {
            $metadata = Read-JsonFile (Join-Path $dataPath 'export.json')
            if ($metadata.status -ne 'exported') { Add-Finding error integrity incomplete-list "List '$($summary.title)' has status '$($metadata.status)'." $id }
            if ($metadata.sourceListId -ne $id -or $metadata.sourceWebUrl.TrimEnd('/') -ine $summary.webUrl.TrimEnd('/')) { Add-Finding error integrity list-identity "List '$($summary.title)' has mismatched export metadata." $id }
            if (Test-Path -LiteralPath (Join-Path $dataPath 'items.partial.jsonl')) { Add-Finding error integrity partial-file "List '$($summary.title)' retains a partial data file." $id }
            $inventoryFields = Join-Path $run "inventory/$($summary.key.Split('/')[0])/lists/$id-fields.json"
            if ((Get-FileHash -LiteralPath $inventoryFields).Hash -ne (Get-FileHash -LiteralPath (Join-Path $dataPath 'fields.json')).Hash) { Add-Finding error integrity schema-copy-mismatch "List '$($summary.title)' data schema differs from inventory." $id }
            $expected = @(@('ID','FSObjType') + @($summary.fields.internalName) | Sort-Object -Unique)
            if (@(Compare-Object $expected @($metadata.expectedFields)).Count -gt 0) { Add-Finding error integrity expected-fields-mismatch "List '$($summary.title)' metadata field list differs from its schema." $id }
            foreach ($field in $summary.fields) {
                if (-not $field.knownType) { Add-Finding warning extraction field-type-review "List '$($summary.title)' field '$($field.internalName)' uses type '$($field.type)'; any returned portable value is retained, but type-specific completeness needs review." $id $field.internalName }
                if ($field.appendOnly) { Add-Finding warning extraction append-history-excluded "List '$($summary.title)' field '$($field.internalName)' is append-only; history is not exported." $id $field.internalName }
            }
            $attachmentCount = 0
            # Stream JSONL. Retain only IDs and distinct lookup references for
            # cross-list checks, never entire rows or confidential values.
            $reader = [IO.StreamReader]::new((Join-Path $dataPath 'items.jsonl'))
            try { while ($null -ne ($line = $reader.ReadLine())) {
                $row = ConvertFrom-Json -InputObject $line -AsHashtable -ErrorAction Stop
                $summary.rowCount++
                $itemId = 0
                if ($null -eq $row -or -not $row.ContainsKey('sourceItemId') -or -not [int]::TryParse([string]$row.sourceItemId, [ref]$itemId) -or $itemId -le 0 -or -not $summary.itemIds.Add($itemId)) { throw "Invalid or duplicate source item ID on line $($summary.rowCount)." }
                if ($row.values -isnot [Collections.IDictionary]) { throw "Invalid values object for item $itemId." }
                $missing = @($expected | Where-Object { -not $row.values.Contains($_) })
                if ($missing.Count) { throw "Item $itemId is missing fields: $($missing -join ', ')." }
                if ($null -eq $row.values.ID -or [int]$row.values.ID -ne $itemId -or $null -eq $row.values.FSObjType -or [int]$row.values.FSObjType -ne 0) { throw "Item $itemId has mismatched ID or unsupported FSObjType." }
                $summary.fieldValuesChecked += $expected.Count
                if ($row.values['Attachments'] -eq $true) { $attachmentCount++ }
                foreach ($field in $summary.fields | Where-Object { $_.type -in @('Lookup','LookupMulti') -and $_.lookupList -and -not $_.systemLookup }) {
                    foreach ($value in @($row.values[$field.internalName])) {
                        if ($null -eq $value) { continue }
                        if ($value -is [Collections.IDictionary] -and $value['kind'] -eq 'lookup' -and [int]$value['sourceLookupId'] -gt 0) {
                            if (-not $summary.lookupReferences.ContainsKey($field.internalName)) { $summary.lookupReferences[$field.internalName]=[Collections.Generic.HashSet[int]]::new() }
                            $null = $summary.lookupReferences[$field.internalName].Add([int]$value.sourceLookupId)
                        } else {
                            Add-Finding warning extraction lookup-value-unverifiable "List '$($summary.title)' item $itemId field '$($field.internalName)' has a non-null lookup without a positive typed source ID; its reference cannot be verified." $id $field.internalName
                        }
                    }
                }
            } } finally { $reader.Dispose() }
            if ($summary.rowCount -ne $metadata.exportedCount) { Add-Finding error integrity record-count "List '$($summary.title)' JSONL count differs from export.json." $id }
            if ($summary.rowCount -ne $metadata.sourceReportedItemCount) { Add-Finding warning extraction source-count-changed "List '$($summary.title)' exported $($summary.rowCount) rows; SharePoint reported $($metadata.sourceReportedItemCount). Source changes or visibility differences require review." $id }
            if ($attachmentCount -gt 0) { Add-Finding warning extraction attachments-excluded "List '$($summary.title)' has $attachmentCount item(s) with attachments; files were not exported." $id }
        } catch { Add-Finding error integrity invalid-list-artifacts "List '$($summary.title)': $($_.Exception.Message)" $id }
    }
    # Detect data written for lists that were never approved.
    $dataRoot = Join-Path $run 'data'
    if (Test-Path -LiteralPath $dataRoot) {
        foreach ($file in Get-ChildItem -LiteralPath $dataRoot -Recurse -File | Where-Object { $_.Name -in @('items.jsonl','items.partial.jsonl','export.json') }) {
            $key = "$($file.Directory.Parent.Name)/$($file.Directory.Name)"
            if (-not $selected.ContainsKey($key)) { Add-Finding error integrity unselected-data "Data artifact exists for unconfirmed list '$key'." }
        }
    }
    $dependencies = [Collections.Generic.List[object]]::new()
    foreach ($summary in $catalogue.Values | Sort-Object title) {
        foreach ($field in $summary.fields | Where-Object { $_.type -in @('Lookup','LookupMulti') -and $_.lookupList -and -not $_.systemLookup }) {
            $targetId = [guid]::Empty
            $targetWebId = [guid]$summary.webId
            $resolved = [guid]::TryParse($field.lookupList, [ref]$targetId)
            if ($field.lookupList -eq 'Self') { $targetId=[guid]$summary.listId; $resolved=$true }
            if ($field.lookupWebId) { $resolved = [guid]::TryParse($field.lookupWebId, [ref]$targetWebId) -and $resolved }
            if ($targetWebId -eq [guid]::Empty) { $targetWebId=[guid]$summary.webId }
            $targetKey = "web-$targetWebId/$targetId"
            $target = if ($resolved -and $catalogue.ContainsKey($targetKey)) { $catalogue[$targetKey] } else { $null }
            $targetSelected = $null -ne $target -and $target.selected
            $referenceIds = @(if ($summary.lookupReferences.ContainsKey($field.internalName)) { $summary.lookupReferences[$field.internalName] })
            $missingIds = @($referenceIds | Where-Object { -not $targetSelected -or -not $target.itemIds.Contains($_) })
            $dependencies.Add(@{ sourceListId=$summary.listId; sourceTitle=$summary.title; sourceSelected=$summary.selected; field=$field.internalName; targetList=$field.lookupList; targetWebId=$targetWebId.ToString(); targetTitle=$(if ($null -ne $target) {$target.title} else {''}); targetSelected=$targetSelected; showField=$field.showField; primaryField=$field.primaryField; referencedItemCount=$referenceIds.Count; unresolvedItemCount=$missingIds.Count })
            if ($summary.selected -and -not $targetSelected) { Add-Finding warning migration lookup-target-not-exported "List '$($summary.title)' field '$($field.internalName)' refers to a list outside the confirmed data selection; mapping or a separately approved export is required." $summary.listId $field.internalName }
            if ($summary.selected -and $missingIds.Count -gt 0) { Add-Finding warning extraction unresolved-lookup-items "List '$($summary.title)' field '$($field.internalName)' has $($missingIds.Count) distinct referenced item(s) absent from exported target rows." $summary.listId $field.internalName }
        }
    }
    $selectedSummaries = @($catalogue.Values | Where-Object selected)
    $rowCount = [long]0; $checkedValues = [long]0; $selectedFieldCount = 0
    foreach ($summary in $selectedSummaries) { $rowCount += $summary.rowCount; $checkedValues += $summary.fieldValuesChecked; $selectedFieldCount += $summary.fieldCount }
    if ($manifest.listData.status -eq 'exported' -and ($manifest.listData.exportedListCount -ne $selected.Count -or $manifest.listData.exportedItemCount -ne $rowCount)) { Add-Finding error integrity manifest-counts 'Manifest export counts do not match selection and records.' }
    $errors = @($findings | Where-Object severity -eq 'error').Count
    $warnings = @($findings | Where-Object { $_.severity -eq 'warning' -and $_.category -ne 'migration' }).Count
    foreach ($summary in $catalogue.Values) { $summary.Remove('itemIds'); $summary.Remove('lookupReferences') }
    return @{
        schemaVersion='1.0.0'; runId=$manifest.runId; inspectedUtc=[DateTime]::UtcNow.ToString('o'); sourceManifestStatus=$manifest.status
        status=$(if ($errors) {'failed'} elseif ($warnings) {'passed-with-warnings'} else {'passed'}); errorCount=$errors; warningCount=$warnings
        selectedListCount=$selected.Count; exportedRowCount=$rowCount; selectedFieldCount=$selectedFieldCount; fieldValuesChecked=$checkedValues
        lists=@($catalogue.Values | Sort-Object title); dependencies=$dependencies.ToArray(); templates=$templates.ToArray(); findings=$findings.ToArray()
        scope=@('Current list field values only; nulls do not prove non-null type compatibility.','Artifact checks cannot establish source snapshot consistency, item permission completeness or historical values.','No documents, attachments, versions, comments, page bodies, group memberships or item/folder permissions are extracted.','Source users, lookup IDs, taxonomy, content types and URLs need destination mapping. Templates are not deployment-ready.')
    }
}

function Write-ExportInspectionReport {
    param([Parameter(Mandatory)]$Inspection, [Parameter(Mandatory)][string]$Path)
    function Escape-Cell($Value) { return ([string]$Value).Replace('|','\|').Replace("`r",' ').Replace("`n",' ') }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("# Export inspection: $($Inspection.runId)")
    $lines.Add('')
    $lines.Add("Result: **$($Inspection.status)**. $($Inspection.selectedListCount) confirmed lists, $($Inspection.exportedRowCount) rows, $($Inspection.selectedFieldCount) field definitions, $($Inspection.fieldValuesChecked) field values checked. Errors: $($Inspection.errorCount); extraction warnings: $($Inspection.warningCount).")
    $lines.Add('')
    $lines.Add('This inspection reads saved files only. It does not authenticate or contact SharePoint. The original manifest and data remain unchanged.')
    $lines.Add('')
    $lines.Add('| Confirmed list | Rows | Fields |')
    $lines.Add('| --- | ---: | ---: |')
    foreach ($list in $Inspection.lists | Where-Object selected) { $lines.Add("| $(Escape-Cell $list.title) | $($list.rowCount) | $($list.fieldCount) |") }
    $lines.Add('')
    $lines.Add('## Findings')
    $lines.Add('')
    if ($Inspection.findings.Count -eq 0) { $lines.Add('No artifact issues detected within the inspection scope.') }
    foreach ($finding in $Inspection.findings) { $lines.Add("- [$($finding.category) / $($finding.severity) / $($finding.code)] $(Escape-Cell $finding.message)") }
    $lines.Add('')
    $lines.Add('## Selected lookup dependencies')
    $lines.Add('')
    $lines.Add('| Source list | Field | Target list | Target selected | Referenced IDs | Unresolved IDs |')
    $lines.Add('| --- | --- | --- | --- | ---: | ---: |')
    foreach ($dep in $Inspection.dependencies | Where-Object sourceSelected) { $lines.Add("| $(Escape-Cell $dep.sourceTitle) | $(Escape-Cell $dep.field) | $(Escape-Cell $dep.targetTitle) | $($dep.targetSelected) | $($dep.referencedItemCount) | $($dep.unresolvedItemCount) |") }
    $lines.Add('')
    $lines.Add('## Scope and remaining migration work')
    $lines.Add('')
    foreach ($note in $Inspection.scope) { $lines.Add("- $note") }
    $lines.Add('')
    $lines.Add('The companion JSON contains profiles for every inventoried field, including unselected lists, field type counts, schema flags, taxonomy settings and dependencies. An unselected schema is not evidence that its data was exported or its non-null values were tested.')
    [IO.File]::WriteAllLines($Path, $lines, [Text.UTF8Encoding]::new($false))
}
