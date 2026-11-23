# Export capabilities and limitations

The saved run `20261123T190059Z-9099f9ee` contains five confirmed lists and nine records. Its 461 selected field definitions correspond to 813 field values across those records. Offline inspection found no missing fields, mismatched or duplicate item IDs, missing records relative to the saved counts, or unresolved populated business lookup references. The approvals list is empty, with a valid empty JSONL file. None of the exported rows indicates attachments. This verifies the saved artifacts; it cannot prove that the source was unchanged or that the signed-in user could see every item.

The original `completed-with-limitations` label was unconditional. New exports report `completed`, `completed-with-warnings`, or `failed` based on artifact checks. Deployment readiness is recorded separately as `not-implemented`. Existing source artifacts and manifests are preserved; a separate inspection report explains their results.

## PnP retrieval constraints

| Constraint | Effect | Handling in this exporter |
| --- | --- | --- |
| CAML lookup projection | Queries selecting many lookup/person/taxonomy columns can hit the lookup threshold or omit columns. PnP documents a 12-lookup projection limit. | Page only IDs, then explicitly load fields by item ID. Validate every expected field. A missing key fails; an explicit null is preserved. |
| Native ID versus indexed ID | Loading the indexed `ID` field does not guarantee the CSOM `Id` property was loaded. | Use `-Includes Id`; validate both IDs against the enumerated ID; reject duplicate enumeration. |
| Built-in `ContentType` computed field | This source rejected an indexed read with `Invalid request.` | Use `-IncludeContentType` and preserve `ContentType.Name`; preserve `ContentTypeId` separately. This is not a general bypass for arbitrary invalid fields. |
| Large lists and throttling | Paging does not remove all list-view or resource limits. Per-item field reads cost additional calls. | Sequential reads, PnP retry handling, streamed output and explicit failure/partial files if retries are exhausted. No custom retry storm or unbounded concurrency. |
| Concurrent updates and permissions | Enumeration, field reads and discovery are separate requests, not a snapshot. Visibility can be narrower than list metadata counts. | Deleted/unreadable items fail; count differences generate specific warnings. Offline inspection cannot establish source consistency or permission completeness. |

Sources: [PnP field retrieval](https://pnp.github.io/powershell/cmdlets/Get-PnPListItem.html#-fields), [installed-version command source, v3.5.0](https://raw.githubusercontent.com/pnp/powershell/v3.5.0/src/Commands/Lists/GetListItem.cs), and [Microsoft throttling guidance](https://learn.microsoft.com/en-us/sharepoint/dev/general-development/how-to-avoid-getting-throttled-or-blocked-in-sharepoint-online). Native ID and computed ContentType behavior were previously reproduced against this source; the current work used saved artifacts and offline fixtures only.

## Field value coverage

| Field family | Exported representation | Remaining limits |
| --- | --- | --- |
| Text, note, HTML, choice, numeric, currency, boolean, date/time, GUID, counters | Returned primitive values; multichoice remains an array, including empty/single-value arrays. | Rich text and hyperlinks can reference external content. Only current returned note values are included; append-only history is reported as excluded. |
| Computed and calculated | Returned result plus original field schema; ContentType uses its navigation property. | Results and read-only system columns are not writable destination data. Recalculation/import rules are separate work. |
| Lookup / LookupMulti | Typed source item ID and display value; arrays remain arrays. | Destination IDs need mapping. Audit resolves GUID and Self targets and checks distinct populated references against exported target IDs. Unselected dependencies are reported, never automatically selected. |
| Built-in lookup projections | Returned values and original schema are preserved. | `Docs`, storage metrics and `AppPrincipals` projections are not business-list dependencies. This distinction is made from source schema attributes, not the word Lookup alone. |
| Person / group | Source lookup ID, display value and email; supports arrays. | IDs are source-site-specific. Email can be absent, especially for groups; identity resolution is separate. |
| URL | Typed URL and description. | Linked file/image bytes are not included. |
| Content type ID | Typed source ID string. | Destination content type mapping is separate. |
| Managed metadata, single and multiple | **Added:** term GUID, label and source WssId; actual CSOM collections preserve zero/one/many terms. | Term store definitions are not exported. WssIds are local references, not portable destination identities. Schema profiles retain term set/store/anchor/hidden-note field settings. |
| Geolocation | **Added:** latitude, longitude, altitude and measure in a typed object. | Does not infer or geocode addresses. Modern Location is a different representation. |
| Modern Location / image (Thumbnail) | Preserve CSOM string payloads verbatim when returned. | Embedded assets are not downloaded; other runtime object shapes fail explicitly. Non-null examples from this source were not available. |
| Attachment / file fields | Flag or metadata/reference value. | Attachment binaries, library files, versions, comments and page bodies are outside current scope. Attachment flags produce a specific warning when true. |
| External/custom/specialized fields | Preserve supported primitive or typed values if returned. Unknown schema types receive a review warning for selected lists. | Unknown complex objects fail with list, item and field context. No silent conversion to display strings. External systems and custom field semantics are not reconstructed. |

The inventory contains managed metadata on Site Assets and geolocation plus specialized scheduling fields on Events. These were not among the five confirmed data exports. The new serializers have been tested with real local CSOM value objects, including collections; that does not claim a live export of those unselected lists.

Schema interpretation follows [Microsoft's Field element reference](https://learn.microsoft.com/en-us/sharepoint/dev/schema/field-element-field). Typed managed metadata and geolocation members are documented in [TaxonomyFieldValue](https://learn.microsoft.com/en-us/dotnet/api/microsoft.sharepoint.client.taxonomy.taxonomyfieldvalue?view=sharepoint-csom) and [FieldGeolocationValue](https://learn.microsoft.com/en-us/dotnet/api/microsoft.sharepoint.client.fieldgeolocationvalue?view=sharepoint-csom).

## Templates and destination dependencies

The saved template has 13 list definitions, no data rows or file entries, and two nested list security sections (Site Assets and Site Pages). The inventory has 25 lists/libraries, while data selection covers 11 generic lists and five Yes decisions. These are different scopes; template, inventory and data counts need not match. The exporter uses a fixed Fields/ContentTypes/Lists handler set. A selected hidden list can have inventoried schema/data without a corresponding template definition.

The audit checks template XML and rejects unexpected embedded data rows/files; it reports security sections separately. It preserves the raw template, including security, and does not authorize applying it. Schema serialization is not a complete migration: permissions, identities, lookup IDs, taxonomy and URLs need destination planning. The seven business lookup fields across the confirmed lists point to selected lists, and every populated reference resolves within saved data. A sensible future import order is BMI Department, BMI Cost Center, ITS Budget Plan, then ITS Monthly Actual; BMI Budget Plan Approvals depends on BMI Department. No import is implemented here.

PnP's template `includeItems` behavior differs for lists and libraries, and its extraction options have their own version-dependent constraints. Keeping list rows in separately confirmed JSONL artifacts avoids coupling confirmation to template item extraction. See [PnP extraction configuration](https://pnp.github.io/powershell/articles/extract-configuration.html).

## Offline validation

Run from the `PnP Pipelines` folder:

```powershell
./Invoke-ExportInspection.ps1 -RunPath '../runs/20261123T190059Z-9099f9ee'
./tests/Test-ExportFoundation.ps1
./tests/Test-ExportOrchestration.ps1
./tests/Test-ExportInspection.ps1
```

Inspection does not load PnP or authenticate. It writes uniquely named JSON and Markdown reports inside the existing ignored run folder and leaves original evidence unchanged. New exports run the same inspection automatically and save `inspection.json` / `inspection.md`. Tests use temporary files and local CSOM fixtures; all orchestration network commands are mocked. No new tenant connection or live test was performed for this change.
