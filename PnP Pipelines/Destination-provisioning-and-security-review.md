# Destination provisioning and security recreation review

## Alan Newbold | AI Solutions Engineer | developer@e-newbold.com

Status: requirements and proposed design. Destination deployment, security recreation, list-data import, and target validation are not implemented. The current exporter is an unverified foundation; its results must not be assumed complete or ready to apply.

## Desired result

Provision the supported source site structure into a target SharePoint Online site collection, reproduce the portable SharePoint group and permission model at web and list/library scope, and then import selected list records. Do not copy document-library content or source group memberships. Report nonportable access and unsupported dependencies; structural equivalence does not establish equivalent user access.

## Inputs and prerequisites

- A complete, reviewed source run with compatible schema and PnP versions, per-web templates, security inventory, list field metadata, selected list data, explicit gaps and integrity checks. The current `completed-with-limitations` result is not a deployment-ready package and does not prove source coverage.
- A distinct target environment profile with tenant ID, root URL, client ID, authentication, site type and owner or existing-site mode. Verify the connected tenant and the actual site collection root before making changes. The initial recommendation is to use an existing, dedicated test site of the intended type. Site creation is a later capability; a group-connected team site needs different prerequisites from a communication site.
- Target tenant app permissions and the caller's SharePoint rights for the requested operations. Check them by operation and site type, including subsite creation and security management. Do not assume successful sign-in implies sufficient permissions.
- A reviewed mapping of source webs, lists, groups, associated Owners/Members/Visitors roles, permission levels and target-specific group owners. The mappings use source IDs for correlation and target IDs after resolution. Use unambiguous target paths/IDs, not display names alone. A group owner may be a SharePoint group or a tenant-specific principal; every recreated group needs a valid target owner.
- A protected target administrator or equivalent recovery principal, approved target-side sharing/access posture, and an agreed policy for pre-existing target grants. Provision sensitive list records only after the resulting access posture has been verified.

## Proposed sequence

1. **Validate package and target:** reject failed, incomplete, incompatible or unreviewed artifacts. Validate tenant, URL, permissions, site type, parent-child hierarchy, expected list types, mappings, field/lookup/term-set dependencies and conflicts. Detect external principals, system-generated permissions, unsupported artifacts and tenant-specific references. No writes in this phase.
2. **Produce a deployment plan:** resolve create, reuse, update, skip and blocked actions. Include target URL, planned permission and inheritance changes, existing grants retained, data import selection, unresolved issues and expected differences. Store a content hash of the reviewed package and plan; check the target has not materially changed before execution. The first implementation should support a dry run and a separate explicit execution mode.
3. **Provision structure:** use the existing target root, resolve or create child webs parent first, then apply sanitized per-web templates in dependency order. Create/resolve shared fields, content types and lists before lookups or data. Match existing objects using explicit mapping or verified web-relative URLs and types; a same-named but different list is a conflict. Record actual target IDs. Site creation and subweb support require separately tested tenant and template compatibility.
4. **Provision roles and groups:** resolve built-in roles against the target, including localization; compare their permissions, not just names. Create or match custom roles with their expected permission bits. Create or match site-collection SharePoint groups once; set target owners and apply supported group settings. Match associated groups deliberately; preserve the destination's administrator access and group-connected site behavior. Do not copy source membership.
5. **Reconcile access:** apply the reviewed site and uniquely secured list/library assignments to mapped SharePoint groups. Preserve inheritance for objects intended to inherit. For unique objects, establish unique permissions and reconcile explicitly; do not break inheritance blindly. Track retained target grants and report differences from the source. Ignore system-generated Limited Access as a directly assignable role; validate the practical outcome instead.
6. **Verify security before data:** compare target inheritance, role definitions and SharePoint group assignments against the approved plan; report retained extra grants, missing roles, nonportable principals and unknown effective access. If checks fail, do not import records. Complete target group membership separately using the client's process.
7. **Import data and validate:** only after schemas, taxonomy dependencies, identity decisions and security checks succeed, import allowlisted list records in dependency order and resolve target item IDs and lookup values. Compare record counts and supported field values; report failures and excluded features. Preserve durable checkpoints and source-to-target mappings for reruns.

## Security reconciliation decisions

The first release should be conservative on existing targets: do not remove existing assignments, reset inheritance, replace associated groups, or change an existing role definition automatically. Show these as conflicts or retained extras in the plan. An exact replica cannot be claimed while extra target grants remain. A future explicit reconciliation policy can authorize particular removals after those changes are reviewable and recoverability is verified.

For a uniquely secured source list, copying the target parent's assignments when breaking inheritance can retain unwanted access; breaking without copying can interrupt access or disrupt recovery. The executor must calculate the intended target-specific state, identify the recovery principal and explicitly choose a tested inheritance operation and reconciliation sequence. Never use `ClearSubScopes` by default: it can affect unique permissions beneath the list. If the source list inherits while an existing target list has unique permissions, fail or report a conflict by default; resetting target inheritance changes existing security.

Preserve a private, controlled provisioning boundary throughout creation and data import. Merely applying the right SharePoint group bindings does not guarantee access equivalence: direct assignments, Entra/Microsoft 365 groups, sharing links, site collection administrators and target group membership may differ. Treat them as unresolved or explicitly accepted target exceptions.

## Gaps in the current exporter

- The manifest records web URLs and IDs but not explicit parent keys, depth, web template, locale or site type. These are needed for reliable hierarchy planning and creation.
- The list inventory has IDs, names and types but lacks a verified list root URL, a cross-tenant mapping key, a supported/excluded classification and complete dependency metadata. Source IDs cannot identify target objects.
- Group inventory captures ID, title, login and description but not group owner, settings, associated-group role or a deduplicated collection-wide identity. Add these before group recreation.
- Role assignments and permission bits are captured, but actual coverage and CSOM loading have not been tested in a live tenant. Add explicit principal classification, system-generated role handling and source-to-target comparison tests.
- XML templates are generated but not inspected or sanitized. Excluding `SiteSecurity` as a handler alone is not proof that list-specific security embedded in list definitions cannot be applied. Inspect the template model, remove or block all unapproved security and data, and verify actual application behavior in a disposable tenant before enabling deployment.
- Managed metadata term sets, lookup dependencies, source/target principal mappings, list data type fidelity, package integrity, signed-off coverage and destination checks are not implemented. Exported list data is not currently importable by the tool.

## Verification cases

Use disposable source and destination sites and representative client identities. Test nested webs, existing default groups, a custom group with a target owner, custom permission bits, inherited and uniquely secured lists/libraries, differing site languages, target-side extra grants, Microsoft 365 group-connected sites, missing principals, Limited Access, denied reads and interrupted deployments. Verify that disabled security means no security changes from templates or scripts. Confirm import stays blocked on unresolved access, lookups, or term sets. Test an identical rerun and a changed-target rerun, and report partial operations with recovery instructions.

## Relevant commands and references

- [Create target sites](https://pnp.github.io/powershell/cmdlets/New-PnPSite.html) and [child webs](https://pnp.github.io/powershell/cmdlets/New-PnPWeb.html)
- [Apply site templates](https://pnp.github.io/powershell/cmdlets/Invoke-PnPSiteTemplate.html)
- [Create SharePoint groups](https://pnp.github.io/powershell/cmdlets/New-PnPGroup.html), [custom permission levels](https://pnp.github.io/powershell/cmdlets/Add-PnPRoleDefinition.html), [web permissions](https://pnp.github.io/powershell/cmdlets/Set-PnPWebPermission.html), and [list permissions](https://pnp.github.io/powershell/cmdlets/Set-PnPListPermission.html)
- [List inheritance controls](https://pnp.github.io/powershell/cmdlets/Set-PnPList.html) and [SharePoint permission levels](https://learn.microsoft.com/en-us/sharepoint/understanding-permission-levels)
