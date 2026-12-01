# SharePoint site collection provisioning: design plan

## Alan Newbold | AI Solutions Engineer | developer@e-newbold.com

Status: design proposal, not an implemented or tested pipeline. The configuration and file names below are contracts for future implementation, not existing commands.

## Objective and boundary

Discover a SharePoint Online site collection, extract its supported structure, security model, and selected SharePoint list records, review the results as navigable SharePoint objects, and provision a comparable solution into a different tenant. Populate the list selection file from discovered generic lists and request a separate Yes/No answer for each list before exporting any records. Document library content remains out of scope. Produce a report that distinguishes what was discovered, packaged, deployed, skipped, and failed. A site template is not a backup or a complete site migration.

The root web and every accessible subweb are in scope. Lists, libraries, fields, content types, views, supported settings, SharePoint groups, custom permission levels, site role assignments and list-level unique permissions are in scope for discovery. The portable security model consists of SharePoint group definitions and their assigned permission levels at each web and uniquely secured list or library. Group membership and direct user or Entra group assignments are tenant-specific; they are not reproduced automatically. Exact template coverage is established by extraction and target verification; do not equate discovery with portability. Record inaccessible or unsupported objects as coverage gaps.

List records are included only for confirmed, selected non-library lists. The initial list-data scope excludes attachments, item versions, item and folder permissions, and folder hierarchy; flag lists using those features as having a data coverage gap. Documents, library files, document versions, and library contents remain excluded. Pages, their contents, images, site assets, and branding files are also excluded by the initial profile. If solution pages or assets are later required, add an explicitly approved asset allowlist and inspect the package before distribution. Forms, Power Apps, flows, SPFx packages, Teams, connected Microsoft 365 groups, taxonomy, labels, external data, and tenant services are dependencies to inventory and disposition individually, not assumed to be portable. List records and security metadata can be sensitive.

## List data contract

- Discover all accessible non-library generic lists, including hidden lists, and regenerate the local selection file with each unselected by default. Ask Yes/No for each discovered list one at a time, identifying it by title, source web and list ID and displaying hidden status and estimated item/column counts. Collect every answer before exporting any list records. Only an explicit Yes selects that list; No or Enter skips it, and invalid input repeats the same question. Save every decision and export only the confirmed lists. Saved or manually edited selection flags are not approval; every run requires fresh answers. No discovered lists or all No answers exports no records. Reject document libraries or other objects that were not discovered as generic lists. Report inaccessible lists and limitations.
- Export records separately from the PnP structure template into versioned per-list JSON or JSONL, plus a field/type manifest. Use stable export keys containing the source web, list and item identity for correlation; retain source item IDs as metadata, never assume they are reused on the target. Preserve nulls, typed values, source field internal names and required dependency metadata. Do not serialize credentials or access tokens.
- Page through all records, respect throttling and retry rules, track counts and failures, and document consistency limits if users edit the source during extraction. Treat incomplete reads as failed, not as an empty list. Record source counts and extraction timestamps so discrepancies are visible.
- Build a dependency graph for lookup lists. Import referenced records first, maintain a durable source-to-target list/item ID map, then resolve lookup values in a second pass. Detect cross-web dependencies, missing references and cycles, and report unsupported or unresolved cases before proceeding; cycles may require a nullable-field two-pass strategy and must not be silently dropped.
- User/person fields require an approved source-to-target identity mapping or an explicit per-field omission/default policy. Managed metadata, hyperlinks, choices, multi-value fields, calculated/read-only fields, content types and required fields require type-specific handling and validation. Report unsupported values and tenant-specific URLs. Preserve author, editor and timestamps only if supported and explicitly chosen; otherwise document target-generated values. Do not claim fidelity for untested field types.
- Import after list schema, content types, views and dependencies exist. Define an explicit conflict key and update/create policy for each list; source SharePoint item IDs alone are not a cross-tenant match key. Keep a persistent mapping and checkpoints, document rerun behavior, and make partial writes recoverable through reconciliation rather than promising rollback. Default unresolved references to failure with an actionable report; capture row-level success and failure without leaking sensitive values into logs.
- Validate source, exported and imported counts, field-level fidelity for supported types, lookup resolution and representative records. Report excluded attachments, versions, security, folders and values. Protect inventory, exports, packages, mapping files and reports in approved storage; use encryption in transit and at rest, least-privilege access, and agreed retention/deletion practices.

## Portable security model

- Record each SharePoint group's source ID, title, description, relevant settings, owner type and associated-group relationship where available. Source IDs are for correlation only. Create or match the corresponding target SharePoint groups using an explicit conflict policy, and record their target IDs. A source user or Entra group owner requires a target-side owner; never copy that principal automatically.
- Capture the names and permission bits of custom permission levels and their assignments to SharePoint groups at each web. Record inheritance and the principal type for every assignment. Provision or match permission levels before applying assignments; compare permissions, not only names.
- For every list and library record whether it inherits permissions. For each with unique permissions, capture each SharePoint group and its bound permission levels. On the target, preserve inheritance for inherited objects; for unique objects, deliberately establish unique permissions and reconcile the desired assignments, including any necessary target administrative access. A uniquely secured list may have zero portable group assignments, which must still be recorded and reviewed.
- Direct users, Entra security groups, Microsoft 365 groups, sharing links, guest access and site collection administrators are not portable SharePoint group assignments. Record their presence as exceptions or dependencies without copying their membership; require a target-specific decision. Because excluding them changes effective access, flag the result as incomplete until the client accepts or resolves each exception. Do not claim equivalent effective access when target group memberships are empty or unknown.
- Reconcile site-level associated Owners, Members and Visitors groups and group-connected site behavior explicitly. A target site may already contain default or Microsoft 365 group-linked assignments: never assume these can be replaced safely. Define create/match/rename behavior and preserve target access before applying changes.
- Template extraction does not guarantee complete portable security. A dedicated security inventory and deployment phase is the source of truth for the group-to-role model; compare its output with the PnP template. Exclude or strip security from template application to avoid duplicate or unmapped assignments, then apply the reviewed model only when security is enabled. Test actual handler behavior and role binding fidelity with the pinned module version.

## Proposed hierarchy

Existing `config/environment.json`, `sharepoint/`, and `PnP Pipelines/` remain in place. The layout below shows intended additions; it does not imply scripts or run outputs already exist.

```text
2 - Design/
  config/
    environment.json                  # Existing local placeholder; preserve
    environment.example.json          # Proposed source/target profile, safe placeholders
    identity-map.example.json          # Proposed principal mapping format
    identity-map.json                  # Local, client-specific mapping; never commit
    list-data-allowlist.json           # Generated list selection; never commit
    extraction-policy.json             # Proposed supported handler and exclusion policy
  PnP Pipelines/
    Site-collection-provisioning-plan.md
    Invoke-SiteCollectionExport.ps1    # Planned entry point
    Invoke-PackageInspection.ps1      # Planned offline exploration
    Invoke-SiteCollectionDeploy.ps1    # Planned target deployment
    Invoke-ProvisioningValidation.ps1 # Planned comparison
    modules/
      Configuration/                  # Validate profiles, paths, and policy
      Connections/                    # Explicit source and target PnP connections
      Discovery/                      # Web graph, objects, security and dependencies
      Extraction/                     # Per-web PnP templates and package checks
      ListData/                       # Record export, ID mapping and import
      Inspection/                     # Normalized object model and queries
      Transformation/                 # Tokens, mappings, portability findings
      Deployment/                     # Site hierarchy and controlled application
      Validation/                     # Reconciliation and evidence
    tests/                            # Contract, fixture, and integration tests
  sharepoint/                         # Existing solution design folders; preserve
  runs/<run-id>/                      # Generated, local, sensitive; exclude from Git
    manifest.json
    inventory/
      site-collection.json
      webs/<web-key>/web.json
      webs/<web-key>/lists.json
      webs/<web-key>/fields.json
      webs/<web-key>/content-types.json
      webs/<web-key>/views.json
      webs/<web-key>/security.json
      dependencies.json
    templates/<web-key>/template.pnp
    templates/<web-key>/template.xml   # Review representation; verify asset references
    data/<web-key>/<list-key>/items.jsonl
    data/<web-key>/<list-key>/fields.json
    reports/coverage.json
    reports/coverage.md
    logs/
  packages/<package-id>/              # Generated release; distribute through approved storage
    manifest.json
    templates/<web-key>/template.pnp
    data/<web-key>/<list-key>/items.jsonl # Only if explicitly selected for delivery
    data/<web-key>/<list-key>/fields.json
    mappings/identity-map.template.json
    reports/portability.md
    checksums.sha256
```

`web-key` and `list-key` are generated, filesystem-safe identifiers; the manifest stores the original URL, web ID, parent key, depth, site type/template, and relative target path. Parent webs must precede children. Do not use source GUIDs as if they were target GUIDs. Keep per-run outputs immutable and identify partial runs as incomplete. Paths in profiles resolve relative to `2 - Design`, not the current shell location. Before producing real runs, explicitly Git-ignore `runs/`, `packages/`, local identity maps and the local list allowlist; the existing ignore file already ignores `environment.json`. An ignore rule is not an access control.

## Environment contract

`config/environment.example.json` illustrates a proposed versioned, non-secret, two-tenant profile. The existing `config/environment.json` is a single-site placeholder and is not compatible with the proposed shape without an explicit migration. Implement a loader that validates schema/version, required values, HTTPS SharePoint URLs, authentication method, output paths, and policy combinations before connecting. A missing or invalid configuration must fail closed. Use separate source and target connections with explicit `-Connection` parameters; never rely on the last connection as the active context.

Interactive authentication is the initial development path. An unattended profile can later reference a managed identity where supported, or a certificate in a trusted store or secret service. Never place private keys, passwords, access tokens, or credentials in JSON, manifests, logs, or packages. Select tenant-specific app permissions and delegated user rights by operation; validate that the discovery identity can see all intended webs and security objects. A successful connection is not proof of complete access.

`applySecurity: false` is a proposed deployment gate: the implementation must not apply security implicitly through a template while the gate is false. Strip or exclude security during template application and execute the separately reviewed security stage only when enabled. The group provisioning and group-role assignment flags only take effect when the master security gate is enabled. `copySourceGroupMembership` remains false. Verify handler behavior for the chosen PnP version. The mapping file is optional when no external principals or target-specific group names are required; where a mapping is required, distinguish SharePoint groups, Entra groups, users, Microsoft 365 groups, and special claims, and report ambiguity. Default unresolved mappings to failure. Do not apply placeholder mappings.

## Workflow

1. **Preflight:** validate the profile and scope; capture PowerShell/PnP module versions, engine, authentication mode, run ID and timestamps. Confirm tenant, site collection, caller access, and target prerequisites. Pin and document the supported PnP version before implementation; use the established engine initially.
2. **Discover:** enumerate the root and subwebs recursively, then query each web explicitly. Inventory site and web settings; lists, libraries, fields, content types and views; site group definitions without memberships; role definitions, inheritance flags and role assignments at web and list level. Distinguish SharePoint group bindings from nonportable principals. Record field schemas and supported properties as well as dependencies, skipped objects, pagination, authorization failures, and API errors. Inventory hidden/system lists and identify them in the confirmation; do not deploy them blindly. Discovery does not read list records; those are handled in the separate confirmed export stage. Item- and folder-level security are excluded.
3. **Extract:** generate one PnP provisioning template per web, with selected handlers and `IncludeSiteGroups` as appropriate. Test the distinction between the source inventory and handler output, including custom roles and list security. Prevent list item extraction, ordinary library files and data-bearing handlers. Extract or convert a reviewable XML representation alongside the `.pnp`; preserve and validate any relative file references. Define how site-collection-scoped resources are handled once rather than duplicated across webs.
4. **Export list records:** populate the selection file from discovered generic lists and obtain a separate Yes/No answer for each list, showing its identity and item/column estimates. Complete all prompts before reading any list records. Record every decision, validate list types, and export only Yes-confirmed lists and their field manifests separately. Record dependencies and counts, and flag attachments, folders, versions and item security as exclusions. Do not include list rows in the structural template as well.
5. **Inspect and transform:** build a normalized object index from inventory and template XML; link each object to its originating web, source identifier, template location and portability findings. Detect tenant URLs, GUIDs, principals, group owners, lookup references and unsupported dependencies. Match SharePoint groups and roles to target objects; map external identities only when specifically required, and parameterize target-specific values, with explicit disposition for every unresolved finding. Review and classify the list data and package contents; checksum the final artifacts.
6. **Deploy:** default to an existing target site. If site creation is later enabled, require an explicit site type, owner, URL and rights. Verify prerequisites, make a plan, apply root/shared dependencies first, then create and apply child webs in parent-first order. In the separately enabled security phase, provision or match custom permission levels and SharePoint groups, then reconcile web and unique list/library group assignments. Populate target memberships only through a separately specified target-side process. In the separately enabled data phase, import selected lists in dependency order and resolve references using durable ID maps. Define existing-object conflict handling and rerun semantics before live use. Do not promise rollback: report partial application and provide reconciliation/recovery steps.
7. **Validate:** rediscover the target and compare normalized objects and security with the source using mappings and expected differences. Compare list record counts, supported field values and lookup mappings. Verify principal resolution, inheritance, assigned roles and representative access; flag unknown effective access. List every missing, unsupported, skipped, or failed artifact. Complete a run only after all mandatory checks pass.

## Offline exploration and object model

Provide both an index and inspectable JSON/XML, independent of a live connection. Preserve normalized IDs plus original source values and API provenance; distinguish source values, desired template values and observed target values. Intended relationships include:

| Object          | Relationship                                                | Example discovery surface                                                             |
| --------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| Site collection | Contains root web                                           | CSOM `Site.RootWeb`                                                                   |
| Web             | Has parent, child webs, lists and role assignments          | REST `/_api/web`, `/_api/web/webs`; CSOM `Web.Webs`                                   |
| List or library | Belongs to a web; has fields, views and content types       | REST `/_api/web/lists`; CSOM `Web.Lists`                                              |
| Site group      | Has members and an owner                                    | REST `/_api/web/sitegroups`; CSOM `Web.SiteGroups`                                    |
| Role definition | Defines permissions available at the web                    | CSOM `Web.RoleDefinitions`                                                            |
| Role assignment | Binds a principal to role definitions on a securable object | REST `/_api/web/roleassignments`; CSOM `RoleAssignments` and `RoleDefinitionBindings` |

REST examples are relative to the relevant web URL. Fetch required properties and related collections explicitly; follow continuation links and record query failures. Security inheritance and role assignments must be examined separately. The offline explorer should support browsing site -> web -> list -> fields/views/security, searching by name/ID/type, inspecting raw and normalized values, viewing parent/child relationships and cross-tenant references, and comparing what the inventory found with what the template represents. Its UI and query mechanism are implementation choices; no explorer is implemented yet.

## Acceptance and delivery checks

- A representative source with a root web, nested subweb, lookup field, custom content type, hidden list, custom permission level and uniquely secured library is fully inventoried or has explicit coverage gaps.
- The package contains records only from allowlisted non-library lists, and no user documents, attachments, page contents or unapproved files. Scan templates and archive contents; an empty inventory of items alone is not proof.
- A clean target receives supported artifacts in dependency order. Source-to-target relationships and declared exclusions are reported; identity IDs and tenant-specific URLs are not copied blindly.
- With security disabled, no template or deployment step applies captured role assignments or memberships. With security enabled, target SharePoint groups and permission levels are matched or created and their bindings match the source at each in-scope web and uniquely secured list/library. Missing or ambiguous required mappings stop that phase and produce an actionable report; no source group memberships are copied.
- With list data import disabled, deployment writes no list records. When enabled, test plain fields, required and multivalue fields, and dependent lookups across at least two lists. Confirm source-to-target ID mapping, counts, unresolved-reference reporting and rerun behavior. Record field types or dependencies the implementation does not support.
- A second controlled run has documented conflict and rerun behavior. Simulated access failures and interrupted deployments remain visible as incomplete, with recovery guidance.
- Test with a disposable site in each tenant and representative target users; compare structure and permissions, including effective access where it can be verified. Record module versions, evidence, and known gaps.

## References

- [PnP site template extraction](https://pnp.github.io/powershell/cmdlets/Get-PnPSiteTemplate.html) and [application](https://pnp.github.io/powershell/cmdlets/Invoke-PnPSiteTemplate.html)
- [PnP subweb discovery](https://pnp.github.io/powershell/cmdlets/Get-PnPSubWeb.html) and [extract configuration](https://pnp.github.io/powershell/articles/extract-configuration.html)
- [PnP authentication](https://pnp.github.io/powershell/articles/authentication.html) and [site creation](https://pnp.github.io/powershell/cmdlets/New-PnPSite.html)
- [SharePoint REST OData queries](https://learn.microsoft.com/sharepoint/dev/sp-add-ins/use-odata-query-operations-in-sharepoint-rest-requests)
- [Experimental provisioning engine](https://pnp.github.io/powershell/articles/experimental-provisioning.html)
