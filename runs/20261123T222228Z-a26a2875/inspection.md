# Export inspection: 20261123T222228Z-a26a2875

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

## Selected lookup dependencies

| Source list | Field | Target list | Target selected | Referenced IDs | Unresolved IDs |
| --- | --- | --- | --- | ---: | ---: |
| BMI Budget Plan Approvals | BMI_x0020_Department | BMI Department | True | 0 | 0 |
| BMI Cost Center | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| ITS Budget Plan | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| ITS Budget Plan | Cost_x0020_Center | BMI Cost Center | True | 1 | 0 |
| ITS Monthly Actual | BMI_x0020_Department | BMI Department | True | 1 | 0 |
| ITS Monthly Actual | Cost_x0020_Center | BMI Cost Center | True | 1 | 0 |
| ITS Monthly Actual | Budget_x0020_Plan | ITS Budget Plan | True | 1 | 0 |

## Scope and remaining migration work

- Current list field values only; nulls do not prove non-null type compatibility.
- Artifact checks cannot establish source snapshot consistency, item permission completeness or historical values.
- No documents, attachments, versions, comments, page bodies, group memberships or item/folder permissions are extracted.
- Source users, lookup IDs, taxonomy, content types and URLs need destination mapping. Templates are not deployment-ready.

The companion JSON contains profiles for every inventoried field, including unselected lists, field type counts, schema flags, taxonomy settings and dependencies. An unselected schema is not evidence that its data was exported or its non-null values were tested.
