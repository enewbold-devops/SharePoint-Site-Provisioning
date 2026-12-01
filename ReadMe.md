<a id="top"></a>

# SharePoint PnP export orchestration — operator guide

## Alan Newbold | AI Solutions Engineer | developer@e-newbold.com

Export a SharePoint Online site collection's supported configuration and inventory, then export current records from the individual lists you confirm **Yes**. Review the results through automatic inspection reports or inspect an existing run entirely offline.

**Location:** `2 - Design/ReadMe.md`  
**Guide reviewed:** 23 November 2026  
**Implementation:** [PnP Pipelines](PnP%20Pipelines/README.md)

Use the navigation links to jump to a task. Expand the **click to expand** sections for examples and troubleshooting. Checklists can be marked in supporting editors or by editing this file. Copy command blocks into PowerShell when you are ready to perform that step; viewing this document does not execute them.

> **Scope:** This solution exports inventory, selected provisioning configuration, and confirmed list records. It is not a complete site backup or a destination deployment/import tool. An export can complete successfully while still requiring migration work before its artifacts can be applied elsewhere.

## Choose your task

| I want to…                                         | Go to                                                         | Contacts SharePoint?                                      |
| -------------------------------------------------- | ------------------------------------------------------------- | --------------------------------------------------------- |
| Run an export with an existing configuration       | [Quick start](#quick-start)                                   | Yes; interactive authentication                           |
| Prepare a machine and source configuration         | [First-time setup](#setup)                                    | Local checks are offline; installation downloads a module |
| Understand each Yes/No prompt                      | [Confirm list data](#confirmation)                            | Part of a live export                                     |
| Export configuration and inventory without records | [Inventory-only export](#inventory-only)                      | Yes; interactive authentication                           |
| Validate saved export files                        | [Offline inspection](#inspection)                             | No                                                        |
| Find and understand the exported files             | [Output reference](#outputs)                                  | No                                                        |
| Understand warnings or a failed run                | [Statuses](#statuses) and [Troubleshooting](#troubleshooting) | Reading saved diagnostics is offline                      |
| Check supported field types and data limits        | [Field coverage](#field-coverage)                             | No                                                        |
| Run local verification checks                      | [Offline tests](#tests)                                       | No                                                        |

<details>
<summary><strong>Full navigation — click to expand</strong></summary>

1. [What is exported](#scope)
2. [Working folder and path rules](#paths)
3. [Quick start](#quick-start)
4. [First-time setup](#setup)
5. [Configuration reference](#configuration)
6. [The export workflow](#workflow)
7. [Confirm list data](#confirmation)
8. [Inventory-only export](#inventory-only)
9. [Output reference](#outputs)
10. [Completion statuses](#statuses)
11. [Offline inspection](#inspection)
12. [Read and explore exported data](#explore)
13. [Field coverage and extraction limits](#field-coverage)
14. [Troubleshooting and recovery](#troubleshooting)
15. [Offline tests](#tests)
16. [Operator checklists](#checklists)
17. [Related documents and references](#references)

</details>

<a id="scope"></a>

## What is exported

The term **site collection export** describes this solution's supported scope, not every component stored in SharePoint. Inventory, templates and record selection have different coverage.

| Component           | Current behavior                                                                                                                                  |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Root web            | Inventories the configured site collection root. A subweb URL is rejected as the starting point.                                                  |
| Subwebs             | Recursively discovers them when `export.includeSubwebs` is `true`.                                                                                |
| Lists and libraries | Inventories discovered lists and libraries, including hidden lists.                                                                               |
| List schemas        | Saves field definitions and schema XML, views, and content types.                                                                                 |
| Security inventory  | Saves web role assignments, site group metadata, role definitions and uniquely secured list assignments.                                          |
| Provisioning XML    | Extracts `Fields`, `ContentTypes`, and `Lists` handlers into one raw XML template per web. Hidden lists are not explicitly included in templates. |
| List records        | Exports current records only from generic lists individually answered Yes. Hidden generic lists can also be selected.                             |
| Inspection          | Checks saved artifacts and produces readable Markdown plus structured JSON findings.                                                              |

**Excluded:** document/library binaries, list attachment files, item versions, comments, page bodies, branding assets, group membership, item/folder permissions and folder hierarchy. An attachment flag or file reference in a record does not mean its file was downloaded. Lists containing folder records fail because folder hierarchy export is not implemented.

**Destination work:** creating sites, applying templates, sanitizing source settings, importing records, mapping identities/lookup IDs, migrating term stores and comparing a destination are not implemented. The exported template can retain source security settings.

[Back to top](#top)

<a id="paths"></a>

## Working folder and path rules

All runnable examples in this guide assume your working directory is **`2 - Design`**, unless a block explicitly says otherwise.

```powershell
Set-Location -LiteralPath 'C:\Users\AlanNewbold\Documents\Bailey Military Institute\2 - Design'
$designRoot = (Get-Location).Path
```

If the project is moved, substitute its actual `2 - Design` path. Quotation marks are needed because folder names contain spaces.

```text
2 - Design/
|-- ReadMe.md                         This operator guide
|-- config/
|   |-- environment.example.json      Configuration starting point
|   |-- environment.json              Local source configuration
|   |-- list-data-allowlist.example.json
|   `-- list-data-allowlist.json       Generated selection record
|-- PnP Pipelines/
|   |-- Invoke-SiteCollectionExport.ps1
|   |-- Invoke-ExportInspection.ps1
|   |-- modules/SiteProvisioning/
|   `-- tests/
`-- runs/                             Default output root
```

| Path or parameter                                     | Resolution rule                                                                                                       |
| ----------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `-ConfigurationPath` on the export script             | Relative to `2 - Design`, even if PowerShell is running elsewhere. Absolute paths are also accepted.                  |
| `paths.runRoot` in configuration                      | Relative to `2 - Design`, or an absolute path. Default: `runs`.                                                       |
| `export.listDataAllowlistPath`                        | Relative to `2 - Design`, or an absolute path. Default: `config/list-data-allowlist.json`.                            |
| `-RunPath` on the inspection script                   | Relative to your **current working directory**, or an absolute path. Pass the run **directory**, not `manifest.json`. |
| Script invocation paths such as `./PnP Pipelines/...` | Relative to your current working directory.                                                                           |

Run output can contain business records and security information. The repository ignores the default `runs` directory and local `environment.json` files. Git ignore rules do not control access to those files. If you choose another output directory, manage its storage and Git exclusion accordingly.

<a id="quick-start"></a>

## Quick start

Use this route when PowerShell, PnP.PowerShell and `config/environment.json` are already configured. For a new installation, start with [First-time setup](#setup).

### 1. Validate the configuration locally

This checks the configuration without authenticating or contacting SharePoint.

```powershell
Import-Module './PnP Pipelines/modules/SiteProvisioning/SiteProvisioning.psm1' -Force

$configuration = Get-ProvisioningConfiguration `
    -Path 'config/environment.json' `
    -DesignRoot (Get-Location).Path

[pscustomobject]@{
    SourceUrl         = $configuration.source.siteCollectionUrl
    IncludeSubwebs    = $configuration.export.includeSubwebs
    IncludeListItems  = $configuration.export.includeListItems
    RunRoot           = $configuration.paths.runRoot
    SelectionFile     = $configuration.export.listDataAllowlistPath
}
```

Check that the source is the intended site collection and `IncludeListItems` is `True` if you want record export. Local validation does not establish that the application registration or your SharePoint permissions work.

### 2. Start the live export

**This command connects to SharePoint and uses interactive sign-in.** The script establishes its own connection; a separate `Connect-PnPOnline` command is not required.

```powershell
& './PnP Pipelines/Invoke-SiteCollectionExport.ps1'
```

For a separately maintained configuration:

```powershell
& './PnP Pipelines/Invoke-SiteCollectionExport.ps1' `
    -ConfigurationPath 'config/inventory-only/environment.json'
```

The alternative file must already exist and use the complete supported configuration schema. The script does not create it for you.

### 3. Answer each list prompt

After discovery, answer `yes` or `no` for each generic list. Enter also means No. All answers are collected before list record extraction begins. See the [confirmation walkthrough](#confirmation).

### 4. Review the result

On success, the script prints two lines similar to:

```text
Export completed. Manifest: C:\...\2 - Design\runs\<run-id>\manifest.json
Artifact inspection: C:\...\2 - Design\runs\<run-id>\inspection.md
```

Open the printed `inspection.md`, then inspect `manifest.json`. A completed inventory-only run, or a run where every list was declined, may legitimately contain no record files. Check `manifest.listData.status` as well as the overall status.

[Back to top](#top)

<a id="setup"></a>

## First-time setup

### Prerequisites

| Requirement              | What to check                                                                                                                                          |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| PowerShell               | Version **7.4.0 or later**, using `pwsh`. Windows PowerShell 5.1 is not supported by this solution.                                                    |
| PnP.PowerShell           | The orchestration imports **3.5.0 or later**. The saved source export used 3.5.0. Newer versions need their own compatibility verification.            |
| Source address           | An HTTPS `*.sharepoint.com` **site collection root** URL, without query parameters, fragments or embedded credentials.                                 |
| Application registration | Your tenant-approved Entra application client ID and appropriate delegated permissions/consent for the intended reads.                                 |
| Operator access          | Access to the intended webs, lists and records, plus the security metadata the inventory reads. Successful sign-in alone does not prove full coverage. |
| Local storage            | Write access and enough space for configuration, XML, JSON, JSONL and inspection reports.                                                              |
| Interactive session      | Someone available for authentication and the per-list Yes/No questions.                                                                                |

The installed PnP 3.5.0 module declares PowerShell 7.4.0 as its minimum. PnP's [installation guidance](https://pnp.github.io/powershell/articles/installation.html) describes installation and version requirements. PnP requires an application registration and permissions; its [authentication guidance](https://pnp.github.io/powershell/articles/authentication.html) explains the interactive flow. This orchestration implements only that authentication method.

<details>
<summary><strong>Check or install PnP.PowerShell — click to expand</strong></summary>

These checks are local:

```powershell
$PSVersionTable.PSVersion
$PSVersionTable.PSEdition

Get-Module -ListAvailable PnP.PowerShell |
    Sort-Object Version -Descending |
    Select-Object Name, Version, PowerShellVersion, Path
```

If you need the version used by the saved export, this installation command downloads it to your user profile; it does not sign in to SharePoint:

```powershell
Install-Module PnP.PowerShell -RequiredVersion 3.5.0 -Scope CurrentUser
```

Use your organization's approved module installation process when applicable. The exporter uses `-MinimumVersion 3.5.0`, not `-RequiredVersion`; installing 3.5.0 does not force the exporter to choose it when other versions are available. The version actually used is recorded in `manifest.json`.

</details>

### Create the local configuration

The following creates the file only when it does not already exist:

```powershell
if (-not (Test-Path -LiteralPath './config/environment.json')) {
    Copy-Item -LiteralPath './config/environment.example.json' `
        -Destination './config/environment.json'
}
```

Open [config/environment.json](config/environment.json) in your editor. Keep the full structure from [environment.example.json](config/environment.example.json), including `schemaVersion: "2.0.0-proposed"`. An older short configuration containing only a few connection values is not compatible.

Replace the values inside its `source` object. This is a **source-section example**, not a replacement for the complete configuration:

```json
{
  "source": {
    "siteCollectionUrl": "https://your-tenant.sharepoint.com/sites/your-site",
    "tenantId": "your-tenant.onmicrosoft.com",
    "entraClientId": "<your-application-client-id-guid>",
    "authentication": {
      "method": "Interactive"
    }
  }
}
```

Use the source tenant ID or tenant domain, and replace the client-ID placeholder with a real nonempty application GUID. Do not store passwords, client secrets or access tokens in this file. `target` and `deployment` are reserved settings and are not used for export, so target placeholders do not need to be populated for this workflow.

Run the [local validation command](#quick-start) before starting a live export. You do not need to create or edit `list-data-allowlist.json`: discovery generates it.

<a id="configuration"></a>

## Configuration reference

JSON booleans must be `true` or `false`, without quotation marks. Keep required properties present, even for capabilities you are not using.

### Settings you can change for an export

| Setting                        | Default/example                   | Meaning                                                                               |
| ------------------------------ | --------------------------------- | ------------------------------------------------------------------------------------- |
| `source.siteCollectionUrl`     | Your site collection root         | Selects the source.                                                                   |
| `source.tenantId`              | Your tenant ID/domain             | Identifies the source tenant.                                                         |
| `source.entraClientId`         | Your application GUID             | Used for interactive authentication.                                                  |
| `export.includeSubwebs`        | `true`                            | `true` includes discovered descendants; `false` restricts processing to the root web. |
| `export.includeListItems`      | `true`                            | Enables per-list prompts and confirmed record extraction. `false` skips both.         |
| `export.listDataAllowlistPath` | `config/list-data-allowlist.json` | Local discovery and decision file, regenerated on every run.                          |
| `paths.runRoot`                | `runs`                            | Parent directory for uniquely named runs.                                             |

### Fixed values for this implementation

| Setting                                 | Required value          |
| --------------------------------------- | ----------------------- |
| `schemaVersion`                         | `"2.0.0-proposed"`      |
| `source.authentication.method`          | `"Interactive"`         |
| `export.listDataSelection`              | `"DiscoveredAllowlist"` |
| `export.includeHiddenListsInInventory`  | `true`                  |
| `export.includeHiddenListsInTemplates`  | `false`                 |
| `export.includeSiteGroups`              | `true`                  |
| `export.inventoryUniqueListPermissions` | `true`                  |

<details>
<summary><strong>Unsupported switches and reserved settings — click to expand</strong></summary>

All of the following must remain **`false`**. Setting them to `true` does not enable an export capability; configuration validation rejects the run.

| Setting                                    | Capability not implemented     |
| ------------------------------------------ | ------------------------------ |
| `export.includeLibraryDocuments`           | Library file binaries          |
| `export.includeListAttachments`            | List attachment files          |
| `export.includeListItemVersions`           | Record version history         |
| `export.includePagesAndPageContents`       | Pages and page bodies          |
| `export.includeFilesAndBrandingAssets`     | Assets and branding files      |
| `export.inventoryGroupMembership`          | Group member enumeration       |
| `export.inventoryItemAndFolderPermissions` | Item/folder security inventory |
| `export.experimentalProvisioningEngine`    | Experimental extraction engine |

`target`, `deployment`, `paths.packageRoot` and `projectName` do not activate additional export or deployment behavior. In particular, `deployment.importListData` does not import records, and `deployment.applySecurity` does not apply permissions. The exporter writes to the source inventory/output files; it does not provision a target.

The `deployment` object later written in a **run manifest** reports readiness. It is distinct from the reserved `deployment` object in the input configuration.

</details>

[Back to top](#top)

<a id="workflow"></a>

## The export workflow

```mermaid
flowchart TD
    A[Validate local configuration] --> B[Create run and sign in]
    B --> C[Discover webs, lists, schemas and security]
    C --> D[Write inventory and XML templates]
    D --> E{List items enabled?}
    E -- No --> I[Inspect saved artifacts]
    E -- Yes --> F[Ask Yes or No for every generic list]
    F --> G[Save all decisions]
    G --> H[Export records from Yes lists only]
    H --> I
    I --> J[Write reports and final manifest]
```

If your Markdown viewer does not render Mermaid, the sequence is: **validate → connect → discover → inventory/templates → collect list decisions → export approved records → inspect → report**.

Inventory and template extraction happen before the list questions. Answering No excludes a list's **record data**, not its discovered schema, security inventory or eligible template definition.

During record extraction, the exporter pages item IDs in batches of 500, then loads inventoried fields explicitly for each item. It streams records to disk and validates field presence and identity. A field returned as null is preserved; an absent field fails the list. Only a fully written list is renamed from `items.partial.jsonl` to `items.jsonl`.

This approach makes extra requests per item. Large lists can take time, and a page size is not a guarantee against SharePoint thresholds, throttling or concurrent changes. PnP provides request retry handling; exhausted failures remain failures rather than silently skipped records. See the [retrieval and field constraints review](PnP%20Pipelines/Export-capabilities-and-limitations.md).

<a id="confirmation"></a>

## Confirm list data

The script asks one question at a time for **every discovered generic list**, including hidden generic lists. Document libraries do not receive record-export questions.

Illustrative prompt:

```text
List 1 of 11: BMI Cost Center
  Web: https://example.sharepoint.com/sites/source | List ID: <list-guid>
  Estimated items: 1 | Columns: 89
Export data from 'BMI Cost Center'? [y/N]: yes
```

| Your answer                      | Result                                 |
| -------------------------------- | -------------------------------------- |
| `y` or `yes`, in any letter case | Select this list's records.            |
| `n` or `no`                      | Skip this list's records.              |
| Enter with no text               | Skip this list's records.              |
| Anything else                    | Repeat the question for the same list. |

**All list decisions are collected before the first list record is read.** There is no final Yes-to-all approval, no automatic dependency selection and no command-line switch that bypasses these questions.

The summary might look like:

```text
Confirmed Yes: 5 of 11 lists; estimated items: 9; estimated columns: 461.
```

These are estimates from discovery. Columns include system and hidden fields; the total is summed across lists, not a count of unique business columns. Item counts can include folders and can change while the run is in progress.

<details>
<summary><strong>How answers are saved and reused — click to expand</strong></summary>

- Discovery regenerates the configured allowlist with all generic lists initially unselected.
- If an older allowlist exists, it is copied into the new run as `previous-list-data-allowlist.json`.
- After the questions, the current allowlist records Yes/No decisions and timestamps.
- The run's `list-data-selection.json` preserves all `decisions`; its `lists` array contains only the selected lists.
- Every run asks fresh questions. Previous Yes answers and manually edited `selected` flags do not authorize a new data export.
- Lists with the same display title are distinguished by web and list ID. Read those identifiers before answering.
- A selected hidden list can have inventory and data without a corresponding provisioning template definition.

</details>

<details>
<summary><strong>What if I select a list with lookups? — click to expand</strong></summary>

The exporter preserves source lookup IDs and display values. It does not automatically select the referenced lists. Select their data separately when you need a self-contained set of business references.

For the current BMI data model, review BMI Department, BMI Cost Center, ITS Budget Plan, ITS Monthly Actual and BMI Budget Plan Approvals together when choosing scope. The inspection report checks populated business references against the selected target rows. SharePoint system projections such as `Docs` are not treated as missing business-list dependencies.

If a target list was answered No, that decision is respected. An unresolved-reference warning explains the resulting limitation. A later export requires fresh confirmations; there is no automatic merge of separate runs.

</details>

<details>
<summary><strong>What if I answer No to everything or make a mistake? — click to expand</strong></summary>

Answering No to every list yields `listData.status = declined`. Inventory, templates and their inspection can still complete.

There is no built-in back button or answer-editing step. If you need to change an answer, stop the run and start a new one. The new run gets a new directory and asks all questions again. Treat the interrupted run as incomplete until its artifacts are reviewed; do not rename partial files to make them appear complete.

</details>

[Back to top](#top)

<a id="inventory-only"></a>

## Inventory-only export

Use this mode to collect supported configuration, schemas, security inventory and XML templates without exporting list records.

1. Open your complete configuration file.
2. Set `export.includeListItems` to `false`.
3. Set `export.includeSubwebs` to the intended scope.
4. Run the normal export command and authenticate.
5. Confirm the manifest shows `listData.status = disabled`.

The allowlist is still generated with all lists unselected, but there are no list questions and no list record reads. This mode still contacts SharePoint; it is not an offline dry run.

If you maintain a separate file, place the complete configuration at `config/inventory-only/environment.json` and use the alternate invocation in [Quick start](#quick-start). If you edited the default file instead, restore `includeListItems` to `true` before your next record export.

There is no implemented `-WhatIf`, unattended mode, data-only mode, resume switch or automatic scheduled-export mode on these entry scripts. Other authentication methods available in PnP are not exposed by this orchestration.

<a id="outputs"></a>

## Output reference

Each attempt creates a new directory with a UTC timestamp and random suffix, such as `20261123T190059Z-9099f9ee`. The default location is `2 - Design/runs/<run-id>`.

```text
runs/<run-id>/
|-- manifest.json
|-- list-data-selection.json                 When list item mode is enabled
|-- previous-list-data-allowlist.json         When a previous allowlist existed
|-- inspection.md                           New successful extraction/inspection flow
|-- inspection.json
|-- inventory/
|   `-- web-<web-guid>/
|       |-- web.json
|       |-- groups.json
|       |-- roles.json
|       |-- lists.json
|       `-- lists/
|           |-- <list-guid>-fields.json
|           |-- <list-guid>-views.json
|           `-- <list-guid>-content-types.json
|-- templates/
|   `-- web-<web-guid>/template.xml
`-- data/                                   Confirmed lists only
    `-- web-<web-guid>/<list-guid>/
        |-- fields.json
        |-- export.json
        `-- items.jsonl                     Or items.partial.jsonl after a failure
```

Early failures may leave only some of these files. An empty confirmed list has a valid, zero-byte `items.jsonl` and an exported count of zero.

| File                                     | Purpose and useful fields                                                                                                                                                  |
| ---------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `manifest.json`                          | Run ID, source URL, timestamps, PnP/PowerShell versions, webs, overall status, list-data summary, inspection summary, warnings/errors and deployment readiness.            |
| `list-data-selection.json`               | `confirmationMode`, `approved`, `reason`, selected `lists`, and every Yes/No `decision`.                                                                                   |
| `inspection.md`                          | Readable results, selected list counts, findings, business lookup dependencies and remaining scope limits.                                                                 |
| `inspection.json`                        | Detailed field profiles for all inventoried lists, including unselected ones, plus dependencies, template findings and validation counts.                                  |
| `web.json`, `groups.json`, `roles.json`  | Web/security metadata, group metadata and role definitions. Groups do not include member lists. Role masks preserve numeric high/low values and readable permission kinds. |
| `lists.json`                             | Discovered list identities, titles, types, hidden flags, item counts and list security summaries.                                                                          |
| `*-fields.json` / `data/.../fields.json` | Original field names, types and schema XML. The data copy is checked against inventory.                                                                                    |
| `template.xml`                           | Raw PnP provisioning XML. It can include security settings; extraction does not approve applying them to another site.                                                     |
| `export.json`                            | List identity, status, counts, timestamps, expected/requested fields, property mappings and exclusions; failed lists also include structured failure context.              |
| `items.jsonl`                            | One JSON object per exported item. Each has `sourceItemId` and a `values` dictionary keyed by field internal name.                                                         |
| `items.partial.jsonl`                    | Incomplete list output, retained to diagnose failure. It is not a completed list export.                                                                                   |

The list title is metadata; output directories use GUIDs. Inventory, template and selected-data counts need not match because their scopes differ.

<a id="statuses"></a>

## Completion statuses

Read the overall status and the list-data status together.

| `manifest.status`            | Meaning and next step                                                                                                                       |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `running`                    | Work started but no final status is recorded. An active or interrupted run is not complete.                                                 |
| `completed`                  | Artifact inspection found no integrity errors or extraction warnings. Review migration findings and confirm the intended data was selected. |
| `completed-with-warnings`    | Export artifacts exist, but specific extraction findings need review in `inspection.md` / `inspection.json`.                                |
| `failed`                     | A request, extraction, serialization or inspection failed. Read `errors` and any affected list's `export.json`.                             |
| `completed-with-limitations` | Legacy status printed unconditionally by an earlier implementation. Run offline inspection to determine the actual findings.                |

| `manifest.listData.status` | Meaning                                                                                                                |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `disabled`                 | `includeListItems` was false; record export was not requested.                                                         |
| `declined`                 | Lists were offered, but none was answered Yes.                                                                         |
| `empty-selection`          | No eligible generic lists were available for selection.                                                                |
| `in-progress`              | The approved list-data phase started and is not yet finalized.                                                         |
| `exported`                 | All selected lists completed record writing. An overall `failed` status can still indicate a later inspection failure. |
| `failed`                   | The active data phase failed. Previously completed list files may remain, but the run is not a successful package.     |

Inspection reports use `passed`, `passed-with-warnings`, or `failed`. Their `warningCount` counts **extraction** warnings, not migration-only warnings. For example, `template-security` can appear as a migration warning while extraction passes. Always review `findings`, even when that count is zero.

Run manifests report `deployment.status = not-implemented` and `deployment.ready = false` when that summary is reached. “Completed” describes export and inspection, not destination readiness.

[Back to top](#top)

<a id="inspection"></a>

## Offline inspection

Use this when you have an existing run and want validation without signing in. The inspection entry script does not load PnP.PowerShell or contact SharePoint. PowerShell 7 and the local solution files are sufficient for this step.

The saved BMI run can be inspected from `2 - Design` with:

```powershell
$runPath = Join-Path (Get-Location).Path 'runs/20261123T190059Z-9099f9ee'

& './PnP Pipelines/Invoke-ExportInspection.ps1' -RunPath $runPath
```

Replace that run ID when inspecting another export. If `paths.runRoot` was customized, use its actual run directory. This command adds uniquely named files such as:

```text
inspection-offline-<UTC-timestamp>-<suffix>.md
inspection-offline-<UTC-timestamp>-<suffix>.json
```

The original manifest, schemas, template and record files remain unchanged. Open the report path printed by the command. A report can be written and then the command can throw because validation found errors; that report contains the diagnostics. Very early failures, such as a missing manifest, can prevent report creation.

<details>
<summary><strong>What inspection checks and what it cannot prove — click to expand</strong></summary>

Inspection checks recorded confirmations, selected-list identity, metadata counts, field coverage, ID consistency, duplicate IDs, schema copies, partial files, unselected data artifacts, template XML, unexpected template rows/files and populated business lookup references. It identifies selected fields requiring special review, including unknown schema types and append-only notes, and flags records indicating attachment files that were not exported.

It cannot prove the source did not change during export, that the signed-in user saw all source items, that historical values were captured, or that every possible non-null field value is supported. An empty list or null field does not exercise that type's non-null serialization. Profiles for unselected lists describe schemas, not exported records.

</details>

<details>
<summary><strong>Known saved-run result — click to expand</strong></summary>

The run `20261123T190059Z-9099f9ee` was inspected offline after the fixes:

| Measure                             | Result |
| ----------------------------------- | -----: |
| Confirmed lists                     |      5 |
| Exported records                    |      9 |
| Selected field definitions          |    461 |
| Field values checked across records |    813 |
| Extraction errors                   |      0 |
| Extraction warnings                 |      0 |

All populated business lookup references resolved within the selected data. The raw template contained two list security sections, reported as a migration finding. These results describe that saved run, not future live executions. See the [capabilities review](PnP%20Pipelines/Export-capabilities-and-limitations.md) for details.

</details>

<a id="explore"></a>

## Read and explore exported data

These examples read local files only. They assume `$runPath` identifies the chosen run as shown above. Record previews may display business data in your console.

<details>
<summary><strong>Show the run summary and decisions — click to expand</strong></summary>

```powershell
$manifest = Get-Content -LiteralPath (Join-Path $runPath 'manifest.json') -Raw |
    ConvertFrom-Json -AsHashtable

$manifest | Select-Object status, runId, startedUtc, completedUtc, pnpVersion
$manifest.listData
$manifest.warnings
$manifest.errors

$selectionPath = Join-Path $runPath 'list-data-selection.json'
if (Test-Path -LiteralPath $selectionPath) {
    $selection = Get-Content -LiteralPath $selectionPath -Raw |
        ConvertFrom-Json -AsHashtable
    $selection.decisions |
        Select-Object title, webUrl, listId, answer, estimatedItems |
        Format-Table -AutoSize
}
```

The selection file is absent when list-item mode was disabled. On a very early failure, the list-data summary may not yet have been written.

</details>

<details>
<summary><strong>List record counts and per-list failures — click to expand</strong></summary>

```powershell
$dataRoot = Join-Path $runPath 'data'
if (Test-Path -LiteralPath $dataRoot) {
    Get-ChildItem -LiteralPath $dataRoot -Recurse -File -Filter 'export.json' |
        ForEach-Object {
            $metadata = Get-Content -LiteralPath $_.FullName -Raw |
                ConvertFrom-Json -AsHashtable
            [pscustomobject]@{
                Title        = $metadata.title
                ListId       = $metadata.sourceListId
                Status       = $metadata.status
                ExportedRows = $metadata.exportedCount
                Operation    = if ($metadata['failure']) {
                    $metadata['failure']['operation']
                } else { $null }
                Error        = $metadata['error']
                DataFolder   = $_.DirectoryName
            }
        } | Format-Table -AutoSize
}
```

Successful list metadata has no `failure` entry, so its diagnostic properties display as blank.

</details>

<details>
<summary><strong>Preview records and field names — click to expand</strong></summary>

Copy a `DataFolder` from the previous listing into this variable:

```powershell
$dataFolder = 'C:\path\to\run\data\web-<web-guid>\<list-guid>'
$itemsPath = Join-Path $dataFolder 'items.jsonl'

Get-Content -LiteralPath $itemsPath -TotalCount 3 |
    ForEach-Object { $_ | ConvertFrom-Json -AsHashtable } |
    ConvertTo-Json -Depth 20

Get-Content -LiteralPath (Join-Path $dataFolder 'fields.json') -Raw |
    ConvertFrom-Json |
    Select-Object internalName, title, typeAsString |
    Format-Table -AutoSize
```

`items.jsonl` is newline-delimited JSON, not a single JSON array. Parse it one line at a time. A simplified, fictional row looks like this:

```json
{
  "sourceItemId": 7,
  "values": {
    "ID": 7,
    "Title": "Example item",
    "Department": {
      "kind": "lookup",
      "sourceLookupId": 2,
      "displayValue": "Example department"
    },
    "OptionalNote": null
  }
}
```

Actual rows contain all expected fields and use their **internal names**, which may contain encoded text such as `_x0020_`. Preserve typed values and arrays when consuming these records. CSV conversion is not a built-in export option and can lose multivalue/type information if flattened without a deliberate mapping.

</details>

<a id="field-coverage"></a>

## Field coverage and extraction limits

| Field family                                                    | Export behavior                                                                              | Interpretation                                                                                              |
| --------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| Text, note, choice, numbers, currency, boolean, date/time, GUID | Preserves returned values. Multichoice preserves array shape.                                | Current values only; rich text can contain links to uncopied assets.                                        |
| Lookup / multiple lookup                                        | Stores `kind`, `sourceLookupId`, `displayValue`; multiple values remain arrays.              | Source IDs require destination mapping.                                                                     |
| Person / group                                                  | Stores `kind = user`, source lookup ID, display value and email when available.              | Email may be absent; identity mapping is separate.                                                          |
| URL                                                             | Stores `kind = url`, URL and description.                                                    | No download of linked files.                                                                                |
| Content type ID                                                 | Stores `kind = contentTypeId` and `sourceId`.                                                | Original source identity.                                                                                   |
| Built-in `ContentType`                                          | Reads `ContentType.Name` through the content type property.                                  | Avoids the invalid indexed-field request observed in the source.                                            |
| Managed metadata                                                | Stores term GUID, label and source WssId; supports single/multiple terms.                    | Does not export term store definitions or map destination WssIds.                                           |
| Geolocation                                                     | Stores latitude, longitude, altitude and measure.                                            | Modern Location is a separate field representation.                                                         |
| Computed/calculated and system fields                           | Preserves the returned result and schema.                                                    | Exported values are not necessarily writable on import.                                                     |
| Modern Location / image payloads                                | Preserves returned strings verbatim.                                                         | Other unsupported object shapes fail; embedded image assets are not copied.                                 |
| Attachments                                                     | Preserves the attachment-present flag.                                                       | A true flag generates an excluded-content warning.                                                          |
| Unknown/custom types                                            | Supported returned primitive/typed values can be retained; unknown schema types are flagged. | Unsupported complex objects fail with field context instead of being silently converted to display strings. |

Explicit field-by-ID reads address the query projection issue documented by [Get-PnPListItem](https://pnp.github.io/powershell/cmdlets/Get-PnPListItem.html#-fields). This solution also explicitly loads the native `Id` property and handles the built-in content type name separately. These changes do not make every custom field or SharePoint feature universally exportable.

See [Export capabilities and limitations](PnP%20Pipelines/Export-capabilities-and-limitations.md) for the detailed matrix, system lookup interpretation and framework constraints.

[Back to top](#top)

<a id="troubleshooting"></a>

## Troubleshooting and recovery

Start with the saved files. An unsuccessful export does not automatically require a new sign-in to diagnose it.

| Symptom                               | First place to look                                                             |
| ------------------------------------- | ------------------------------------------------------------------------------- |
| Script stops before sign-in           | Configuration file, PowerShell version, installed module and local path         |
| Authentication or access fails        | Console error and `manifest.json`, if the run directory was created             |
| A particular list/item fails          | That list's `export.json`: `error`, `failure.operation`, `failure.sourceItemId` |
| Export completes with warnings        | `inspection.md`, then structured `findings` in `inspection.json`                |
| Expected records are absent           | `list-data-selection.json`, `manifest.listData.status`, and per-list counts     |
| Historical “with limitations” message | Run the offline inspection script against that saved run                        |

<details>
<summary><strong>Configuration or module errors — click to expand</strong></summary>

Check that you are using `pwsh`, that PnP.PowerShell 3.5.0 or later is installed, and that the configuration is based on the complete current example. Validate it locally using the command in [Quick start](#quick-start).

Common configuration problems include a placeholder client ID, quoted booleans, missing keys, an unsupported schema version, a subweb URL, or changing an unsupported export switch to true. The exporter enforces a SharePoint Online URL ending in `.sharepoint.com`; other cloud/domain patterns need a code change rather than a configuration workaround.

If local script execution is blocked by your machine's policy, use the organization's approved script execution/signing process. Changing export JSON cannot resolve an operating-system policy block.

</details>

<details>
<summary><strong>Authentication or access denied — click to expand</strong></summary>

Verify the source tenant, application client ID, interactive authentication configuration and the account you chose. The app's consent and the account's access must cover the intended inventory, including security information.

The script does not fall back to another authentication method or silently omit inaccessible objects. Review the captured error and resolve the specific permission or registration issue before rerunning. Offline inspection needs neither sign-in nor tenant access.

</details>

<details>
<summary><strong>Get-PnPListItem: Invalid request — click to expand</strong></summary>

An earlier version requested the built-in computed `ContentType` field through its field indexer. The source rejected that request. The current exporter uses `-IncludeContentType` and maps `ContentType.Name` separately.

Confirm that you are running the current script/module in `PnP Pipelines`, then inspect the affected list's `export.json` and expected/requested field metadata. If the error recurs with this version, another field or request condition may be responsible; the earlier fix is not proof that every `Invalid request` has the same cause. Preserve the list/item context and field schema for diagnosis.

</details>

<details>
<summary><strong>Item not returned, missing Id, missing field, or duplicate ID — click to expand</strong></summary>

The exporter explicitly requests the native `Id` property as well as the indexed `ID` field and checks both against the enumerated item. Earlier behavior around an unloaded native property has been corrected.

A current failure can still indicate a deleted/inaccessible item, a mismatched identity, an absent requested field, or duplicate enumeration. An absent field differs from a returned null. Read the structured failure operation and item ID; do not bypass identity/field checks or replace missing fields with null to force completion.

</details>

<details>
<summary><strong>Unsupported value type or a list containing folders — click to expand</strong></summary>

Serialization errors identify the list, item and field. Compare the field's `typeAsString` and `schemaXml` with the supported-value matrix. Taxonomy and geolocation are supported by the current serializer, but arbitrary complex field objects are not.

Folder records stop the list export because preserving their hierarchy is not implemented. Do not delete or flatten source folders just to make an export pass. Keep the partial output for diagnosis and decide whether that list needs an additional supported extraction path.

</details>

<details>
<summary><strong>Warnings about counts, lookup targets, attachments or append-only notes — click to expand</strong></summary>

| Finding code                 | Interpretation                                                                                               |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------ |
| `source-count-changed`       | Exported rows differ from SharePoint's reported count; source changes or visibility differences need review. |
| `lookup-target-not-exported` | A schema dependency falls outside the selected target data; it is a migration finding.                       |
| `unresolved-lookup-items`    | Populated referenced IDs are absent from the exported target rows.                                           |
| `lookup-value-unverifiable`  | A non-null lookup does not carry a positive typed source ID that the inspector can check.                    |
| `attachments-excluded`       | Some exported records indicate attachments; the files are outside this export.                               |
| `append-history-excluded`    | An append-only note needs version/history extraction to preserve its historical entries.                     |
| `field-type-review`          | A selected field uses a schema type whose specific completeness needs review.                                |

Use the field/list identifiers in the report to assess the actual limitation. Selecting referenced list data on a later run requires fresh Yes answers. No unsupported content switch should be enabled merely to suppress a warning.

</details>

<details>
<summary><strong>Template security or unexpected template content — click to expand</strong></summary>

`template-security` means the raw XML includes security settings. It is a migration finding and does not by itself mean record extraction failed. Review those settings before designing any target deployment; the current exporter does not apply them.

Unexpected embedded data rows or file entries are integrity errors because they fall outside the separately confirmed data export. Review the template and extraction behavior rather than treating the overall run as valid.

</details>

<details>
<summary><strong>Interrupted run, throttling, or retrying an export — click to expand</strong></summary>

Closing PowerShell or interrupting execution can leave a run with partial files or a nonfinal manifest. Inspect it before use. A network or throttling failure can leave the same visible partial-output pattern after retry handling is exhausted.

There is no resume or checkpoint import command. Keep the failed run intact, resolve the specific cause, and rerun the normal entry script. It creates a fresh run directory and asks all list questions again. Do not rename `items.partial.jsonl` to `items.jsonl`, merge different run directories automatically, or treat earlier completed lists as evidence that the full failed run succeeded.

</details>

<a id="tests"></a>

## Offline tests

These scripts use temporary local files, mocked orchestration commands and local CSOM objects. They do not authenticate or contact SharePoint. PnP.PowerShell is required for the CSOM-based test fixtures, even though the standalone inspection command does not require it.

Run each suite in a **fresh PowerShell process** from `2 - Design` so module state and mock functions are isolated:

```powershell
pwsh -NoProfile -File './PnP Pipelines/tests/Test-ExportFoundation.ps1'
pwsh -NoProfile -File './PnP Pipelines/tests/Test-ExportOrchestration.ps1'
pwsh -NoProfile -File './PnP Pipelines/tests/Test-ExportInspection.ps1'
```

| Suite         | Coverage                                                                                                                                          |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Foundation    | Configuration validation, selection/confirmation rules and basic value behavior                                                                   |
| Orchestration | Mocked discovery through export, all confirmations before record reads, fields/IDs, taxonomy, geolocation, counts, streaming and failure handling |
| Inspection    | Saved-artifact integrity, dependencies, confirmation evidence, template checks, array preservation and typed-value fixtures                       |

The 23 November 2026 enhancement verification passed **129 offline checks**. That recorded result does not replace testing after later changes, and these suites do not establish live compatibility with every source schema or PnP version.

<a id="checklists"></a>

## Operator checklists

### Before a live export

- [ ] Open PowerShell 7 and switch to the intended `2 - Design` directory.
- [ ] Confirm PnP.PowerShell 3.5.0 or later is available.
- [ ] Validate the complete configuration locally.
- [ ] Check the source site collection, subweb setting and output location.
- [ ] Choose record export or inventory-only mode.
- [ ] Plan which lists and business lookup targets should receive Yes.
- [ ] Confirm the operator can access the intended data and security inventory.

### During the export

- [ ] Authenticate to the intended source account/tenant.
- [ ] Read each list's title, web URL, list ID and hidden marker.
- [ ] Answer Yes only for the intended record data.
- [ ] Review the final confirmed-list and estimated-count summary.
- [ ] Keep the session open until it reports completion or a failure.

### After the export

- [ ] Record the printed manifest path and run ID.
- [ ] Review overall status **and** `listData.status`.
- [ ] Verify the Yes/No decisions match the intended scope.
- [ ] Review `inspection.md`, including migration findings.
- [ ] Check list counts and any unresolved dependencies or excluded content.
- [ ] Retain failed/partial artifacts as diagnostic evidence.
- [ ] Store the run appropriately for its business data and security content.
- [ ] Treat deployment/import as separate work; exported XML is not automatically ready to apply.

[Back to top](#top)

<a id="references"></a>

## Related documents and references

| Resource                                                                                                        | Use                                                                    |
| --------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| [Pipeline implementation README](PnP%20Pipelines/README.md)                                                     | Concise implementation overview                                        |
| [Capabilities and limitations](PnP%20Pipelines/Export-capabilities-and-limitations.md)                          | Detailed framework, schema and field coverage review                   |
| [Example environment configuration](config/environment.example.json)                                            | Complete supported input schema                                        |
| [Example selection file](config/list-data-allowlist.example.json)                                               | Illustrative shape; actual selection is generated by discovery/prompts |
| [Export entry script](PnP%20Pipelines/Invoke-SiteCollectionExport.ps1)                                          | Live inventory, template and confirmed-data orchestration              |
| [Inspection entry script](PnP%20Pipelines/Invoke-ExportInspection.ps1)                                          | Offline validation of existing runs                                    |
| [Site collection provisioning plan](PnP%20Pipelines/Site-collection-provisioning-plan.md)                       | Future design; not all planned behavior is implemented                 |
| [Destination provisioning and security review](PnP%20Pipelines/Destination-provisioning-and-security-review.md) | Future destination/security decisions                                  |
| [PnP installation documentation](https://pnp.github.io/powershell/articles/installation.html)                   | Module installation and runtime requirements                           |
| [PnP authentication documentation](https://pnp.github.io/powershell/articles/authentication.html)               | App registration and authentication concepts                           |
| [Get-PnPListItem documentation](https://pnp.github.io/powershell/cmdlets/Get-PnPListItem.html)                  | Retrieval parameters and field projection behavior                     |

[Back to top](#top)
