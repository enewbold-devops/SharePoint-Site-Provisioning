> Superseded provisional diagnostic. System lookup classifications were corrected. Use [inspection-offline-20261123T200143Z-a25e51a7.md](inspection-offline-20261123T200143Z-a25e51a7.md).

# Export inspection: 20261123T190059Z-9099f9ee

Result: **passed**. 5 confirmed lists, 9 rows, 461 field definitions, 813 field values checked. Errors: 0; extraction warnings: 0.

This inspection reads saved files only. It does not authenticate or contact SharePoint. The original manifest and data remain unchanged.

| Confirmed list | Rows | Fields |
| --- | ---: | ---: |
| BMI Budget Plan Approvals | 0 | 94 |
| BMI Cost Center | 1 | 89 |
| BMI Department | 5 | 88 |
| ITS Budget Plan | 2 | 94 |
| ITS Monthly Actual | 1 | 96 |

## Findings

- [migration / warning / template-security] Template for web 29583bf9-4659-43f4-91ad-1813e4c247e3 includes 2 security node(s); review before any destination apply.
- [migration / warning / lookup-target-not-exported] List 'BMI Budget Plan Approvals' field '_CommentFlags' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'BMI Budget Plan Approvals' field '_CommentCount' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'BMI Cost Center' field '_CommentFlags' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'BMI Cost Center' field '_CommentCount' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'BMI Department' field '_CommentFlags' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'BMI Department' field '_CommentCount' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'ITS Budget Plan' field '_CommentFlags' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'ITS Budget Plan' field '_CommentCount' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'ITS Monthly Actual' field '_CommentFlags' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.
- [migration / warning / lookup-target-not-exported] List 'ITS Monthly Actual' field '_CommentCount' refers to a list outside the confirmed data selection; mapping or a separately approved export is required.

## Selected lookup dependencies

| Source list | Field | Target list | Target selected | Referenced IDs | Unresolved IDs |
| --- | --- | --- | --- | ---: | ---: |
| BMI Budget Plan Approvals | BMI_x0020_Department | BMI Department | True | 0 | 0 |
| BMI Budget Plan Approvals | _CommentFlags |  | False | 0 | 0 |
| BMI Budget Plan Approvals | _CommentCount |  | False | 0 | 0 |
| BMI Cost Center | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| BMI Cost Center | _CommentFlags |  | False | 0 | 0 |
| BMI Cost Center | _CommentCount |  | False | 0 | 0 |
| BMI Department | _CommentFlags |  | False | 0 | 0 |
| BMI Department | _CommentCount |  | False | 0 | 0 |
| ITS Budget Plan | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| ITS Budget Plan | Cost_x0020_Center | BMI Cost Center | True | 1 | 0 |
| ITS Budget Plan | _CommentFlags |  | False | 0 | 0 |
| ITS Budget Plan | _CommentCount |  | False | 0 | 0 |
| ITS Monthly Actual | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| ITS Monthly Actual | Cost_x0020_Center | BMI Cost Center | True | 1 | 0 |
| ITS Monthly Actual | Budget_x0020_Plan | ITS Budget Plan | True | 1 | 0 |
| ITS Monthly Actual | _CommentFlags |  | False | 0 | 0 |
| ITS Monthly Actual | _CommentCount |  | False | 0 | 0 |

## Scope and remaining migration work

- Current list field values only; nulls do not prove non-null type compatibility.
- Artifact checks cannot establish source snapshot consistency, item permission completeness or historical values.
- No documents, attachments, versions, page bodies, group memberships or item/folder permissions are extracted.
- Source users, lookup IDs, taxonomy, content types and URLs need destination mapping. Templates are not deployment-ready.

The companion JSON contains profiles for every inventoried field, including unselected lists, field type counts, schema flags, taxonomy settings and dependencies. An unselected schema is not evidence that its data was exported or its non-null values were tested.
