[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../modules/SiteProvisioning/SiteProvisioning.psm1') -Force
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Output "PASS: $Message"
}
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('pnp-inspection-test-' + [guid]::NewGuid().ToString('N'))
$webId='550e8400-e29b-41d4-a716-446655440001'
$listId='550e8400-e29b-41d4-a716-446655440002'
$targetId='550e8400-e29b-41d4-a716-446655440003'
$webKey="web-$webId"
$webUrl='https://example.sharepoint.com/sites/fixture'
$dataPath=Join-Path $tempRoot "data/$webKey/$listId"
$targetPath=Join-Path $tempRoot "data/$webKey/$targetId"
$templatePath=Join-Path $tempRoot "templates/$webKey/template.xml"
$manifest=@{runId='fixture';status='completed';webs=@(@{id=$webId;key=$webKey;url=$webUrl});listData=@{status='exported';exportedListCount=2;exportedItemCount=2}}
$selection=@{approved=$true;confirmationMode='PerList';lists=@(@{listId=$listId;webKey=$webKey},@{listId=$targetId;webKey=$webKey});decisions=@(@{listId=$listId;webKey=$webKey;selected=$true;answer='Yes'},@{listId=$targetId;webKey=$webKey;selected=$true;answer='Yes'})}
$fields=@(
    @{internalName='ID';typeAsString='Counter';schemaXml='<Field Type="Counter" />'},
    @{internalName='FSObjType';typeAsString='Integer';schemaXml='<Field Type="Integer" />'},
    @{internalName='Optional';typeAsString='Note';schemaXml='<Field Type="Note" />'},
    @{internalName='Attachments';typeAsString='Attachments';schemaXml='<Field Type="Attachments" />'},
    @{internalName='Department';typeAsString='LookupMulti';schemaXml="<Field Type='LookupMulti' Mult='TRUE' List='{$targetId}' WebId='$webId' ShowField='Title' />"},
    @{internalName='SortBehavior';typeAsString='Lookup';schemaXml='<Field Type="Lookup" List="Docs" ReadOnly="TRUE" SourceID="http://schemas.microsoft.com/sharepoint/v3" />'}
)
$row=@{sourceItemId=1;values=@{ID=1;FSObjType=0;Optional=$null;Attachments=$false;Department=@(@{kind='lookup';sourceLookupId=1;displayValue='Fixture'});SortBehavior=@{kind='lookup';sourceLookupId=900;displayValue='0'}}}
$targetRow=@{sourceItemId=1;values=@{ID=1;FSObjType=0}}
function Write-FixtureRows {
    [IO.File]::WriteAllText((Join-Path $dataPath 'items.jsonl'), ((ConvertTo-Json -InputObject $row -Compress -Depth 10) + "`n"))
    [IO.File]::WriteAllText((Join-Path $targetPath 'items.jsonl'), ((ConvertTo-Json -InputObject $targetRow -Compress -Depth 10) + "`n"))
}
function Get-FixtureInspection { Test-ExportArtifacts -RunPath $tempRoot }
try {
    Write-JsonFile (Join-Path $tempRoot 'manifest.json') $manifest
    Write-JsonFile (Join-Path $tempRoot 'list-data-selection.json') $selection
    Write-JsonFile (Join-Path $tempRoot "inventory/$webKey/lists.json") @(@{id=$listId;title='Fixture';baseType='GenericList'},@{id=$targetId;title='Target';baseType='GenericList'})
    foreach ($id in @($listId,$targetId)) {
        $listFields=if ($id -eq $listId) { $fields } else { @($fields[0],$fields[1]) }
        Write-JsonFile (Join-Path $tempRoot "inventory/$webKey/lists/$id-fields.json") $listFields
        Write-JsonFile (Join-Path $tempRoot "data/$webKey/$id/fields.json") $listFields
        Write-JsonFile (Join-Path $tempRoot "data/$webKey/$id/export.json") @{status='exported';sourceListId=$id;sourceWebUrl=$webUrl;exportedCount=1;sourceReportedItemCount=1;expectedFields=@($listFields.internalName)}
    }
    $null=New-Item -ItemType Directory -Path (Split-Path -Parent $templatePath) -Force
    $template='<pnp:Provisioning xmlns:pnp="http://schemas.dev.office.com/PnP/2022/09/ProvisioningSchema"><pnp:ListInstance><pnp:Security /></pnp:ListInstance></pnp:Provisioning>'
    [IO.File]::WriteAllText($templatePath,$template)
    Write-FixtureRows
    $before=(Get-FileHash -LiteralPath (Join-Path $tempRoot 'manifest.json')).Hash
    $result=Get-FixtureInspection
    Assert-True ($result.status -eq 'passed' -and $result.exportedRowCount -eq 2 -and $result.fieldValuesChecked -eq 8) 'Offline inspection validates field coverage, explicit nulls and counts without importing PnP'
    Assert-True ($result.dependencies.Count -eq 1 -and $result.dependencies[0].unresolvedItemCount -eq 0) 'Built-in Docs lookups are not mistaken for missing lists; business lookup references resolve'
    Assert-True ($result.warningCount -eq 0 -and $result.findings[0].code -eq 'template-security') 'Template security is a migration finding, not a data extraction failure'
    Assert-True ((Get-FileHash -LiteralPath (Join-Path $tempRoot 'manifest.json')).Hash -eq $before -and -not (Get-Module PnP.PowerShell)) 'Offline inspection leaves the manifest unchanged and never loads PnP'
    Write-ExportInspectionReport $result (Join-Path $tempRoot 'report.md')
    Assert-True ((Get-Content -LiteralPath (Join-Path $tempRoot 'report.md') -Raw) -match '2 rows') 'Readable report agrees with structured inspection'

    $row.values.Department[0].sourceLookupId=999
    Write-FixtureRows
    $result=Get-FixtureInspection
    Assert-True ($result.status -eq 'passed-with-warnings' -and $result.dependencies[0].unresolvedItemCount -eq 1) 'Dangling business references are reported with the affected field'
    $row.values.Department[0].sourceLookupId=1
    $typedLookup=$row.values.Department
    $row.values.Department='display text only'
    Write-FixtureRows
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'lookup-value-unverifiable').Count -eq 1) 'Display-only lookup values cannot falsely claim verified references'
    $row.values.Department=$typedLookup
    $row.values.Attachments=$true
    Write-FixtureRows
    $result=Get-FixtureInspection
    Assert-True (@($result.findings | Where-Object code -eq 'attachments-excluded').Count -eq 1) 'Attachment flags produce a concrete excluded-content warning'
    $row.values.Attachments=$false
    $null=$row.values.Remove('Optional')
    Write-FixtureRows
    $result=Get-FixtureInspection
    Assert-True ($result.status -eq 'failed' -and $result.findings.message -match 'missing fields: Optional') 'A missing field fails inspection instead of being treated as null'
    $row.values.Optional=$null
    Write-FixtureRows
    [IO.File]::AppendAllText((Join-Path $dataPath 'items.jsonl'), ((ConvertTo-Json -InputObject $row -Depth 10 -Compress)+"`n"))
    $result=Get-FixtureInspection
    Assert-True ($result.status -eq 'failed' -and $result.findings.message -match 'duplicate source item ID') 'Duplicate JSONL identities are rejected'
    Write-FixtureRows
    $row.values.ID=2
    Write-FixtureRows
    Assert-True ((Get-FixtureInspection).status -eq 'failed') 'Indexed and native source IDs must agree'
    $row.values.ID=1
    Write-FixtureRows
    $selection.decisions[0].answer='No'
    Write-JsonFile (Join-Path $tempRoot 'list-data-selection.json') $selection
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'unconfirmed-selection').Count -eq 1) 'A No decision cannot validate selected data'
    $selection.decisions[0].answer='Yes'
    $selection.approved=$false
    Write-JsonFile (Join-Path $tempRoot 'list-data-selection.json') $selection
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'selection-evidence').Count -eq 1) 'Selected data requires approved per-list confirmation evidence'
    $selection.approved=$true
    $selection.lists=@($selection.lists[0])
    Write-JsonFile (Join-Path $tempRoot 'list-data-selection.json') $selection
    $result=Get-FixtureInspection
    Assert-True (@($result.findings | Where-Object code -eq 'unselected-data').Count -gt 0) 'Data artifacts for an unconfirmed list are detected'
    Assert-True (@($result.findings | Where-Object code -eq 'lookup-target-not-exported').Count -eq 1) 'A missing selected dependency is reported without expanding the selection'
    $selection.lists+=@{listId=$targetId;webKey=$webKey}
    Write-JsonFile (Join-Path $tempRoot 'list-data-selection.json') $selection
    [IO.File]::WriteAllText($templatePath, $template.Replace('<pnp:Security />','<pnp:DataRow />'))
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'unexpected-template-content').Count -eq 1) 'Unconfirmed rows embedded by template extraction are rejected'
    [IO.File]::WriteAllText($templatePath, '<!DOCTYPE x [<!ENTITY x "value">]><x>&x;</x>')
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'invalid-template').Count -eq 1) 'XML DTDs are prohibited during inspection'
    [IO.File]::WriteAllText($templatePath, $template)
    $fields[2].schemaXml='<Field Type="Note" AppendOnly="TRUE" />'
    Write-JsonFile (Join-Path $tempRoot "inventory/$webKey/lists/$listId-fields.json") $fields
    Write-JsonFile (Join-Path $dataPath 'fields.json') $fields
    Assert-True (@((Get-FixtureInspection).findings | Where-Object code -eq 'append-history-excluded').Count -eq 1) 'Append-only notes explicitly disclose missing historical entries'

    # Only local CSOM fixtures below; no connection or ExecuteQuery is used.
    Import-Module PnP.PowerShell -MinimumVersion 3.5.0
    $context=[Microsoft.SharePoint.Client.ClientContext]::new($webUrl)
    try {
        foreach ($termCount in @(0,1,2)) {
            # CSOM expects the type discriminator first in each JSON object.
            $terms=@(for ($i=0; $i -lt $termCount; $i++) { [ordered]@{_ObjectType_='SP.Taxonomy.TaxonomyFieldValue';Label="Term $i";TermGuid=[guid]::NewGuid().ToString();WssId=$i+1} })
            $collection=[Microsoft.SharePoint.Client.Taxonomy.TaxonomyFieldValueCollection]::new($context,'',$null)
            $collection.FromJson([Microsoft.SharePoint.Client.JsonReader]::new([IO.StringReader]::new((ConvertTo-Json -InputObject @{_Child_Items_=$terms} -Depth 10 -Compress)),$context))
            $value=Convert-PortableValue -Value $collection
            Assert-True ($value -is [array] -and $value.Count -eq $termCount) "Taxonomy collection with $termCount term(s) preserves array shape"
            if ($termCount -gt 0) { Assert-True ($value[0].termGuid -eq $terms[0].TermGuid -and $value[0].label -eq $terms[0].Label -and $value[0].sourceWssId -eq 1) 'Taxonomy term identity and local WssId are preserved separately' }
        }
        $term=[Microsoft.SharePoint.Client.Taxonomy.TaxonomyFieldValue]@{TermGuid=$listId;Label='Single';WssId=-1}
        Assert-True ((Convert-PortableValue $term).kind -eq 'taxonomy') 'Single managed-metadata values are supported'
        $value=Convert-PortableValue -Value @($null,@('a','b'),@())
        Assert-True ($value.Count -eq 3 -and $null -eq $value[0] -and $value[1] -is [array] -and $value[1].Count -eq 2 -and $value[2] -is [array] -and $value[2].Count -eq 0) 'Null elements and nested empty/multiple arrays are not flattened'
    } finally { $context.Dispose() }
} finally {
    $resolvedTemp=[IO.Path]::GetFullPath($tempRoot)
    $boundary=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
    if (-not $resolvedTemp.StartsWith($boundary,[StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $resolvedTemp) -notlike 'pnp-inspection-test-*') { throw 'Refusing cleanup outside the test temporary directory.' }
    Remove-Item -LiteralPath $resolvedTemp -Recurse -Force
}
