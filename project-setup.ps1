<#
.SYNOPSIS
    Scaffolds the entire ICM Gumroad autonomous operations workspace in one run.
.PARAMETER RootPath
    Target directory where the workspace will be initialized (default: current directory).
.PARAMETER Force
    Overwrite existing files if they already exist.

# Initialize in the current directory (safe: skips existing files)
pwsh -File scripts/init-icm-workspace.ps1

# Initialize in a new folder and overwrite any existing files
pwsh -File scripts/init-icm-workspace.ps1 -RootPath "C:\Projects\gumroad-autonomous-ops" -Force
    
#>
[CmdletBinding()]
param(
    [string]$RootPath = ".",
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$resolvedRoot = (Resolve-Path -Path $RootPath).Path

function Write-WorkspaceFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,
        [Parameter(Mandatory = $true)]
        [string]$Content
    )

    $fullPath = Join-Path $resolvedRoot $RelativePath
    $parentDir = Split-Path -Path $fullPath -Parent

    if (-not (Test-Path -Path $parentDir -PathType Container)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    if ((Test-Path -Path $fullPath -PathType Leaf) -and (-not $Force)) {
        Write-Output "Skipped existing: $RelativePath"
        return
    }

    # Normalize LF line endings for clean cross-tool/Markdown/JSON handling
    $normalized = $Content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($fullPath, $normalized, [System.Text.UTF8Encoding]::new($false))
    Write-Output "Created: $RelativePath"
}

# 1. Directories
$directories = @(
    ".agent/rules",
    ".agent/workflows",
    "catalog/products",
    "templates",
    "schemas",
    "scripts",
    "runs"
)

foreach ($dir in $directories) {
    $targetDir = Join-Path $resolvedRoot $dir
    if (-not (Test-Path -Path $targetDir -PathType Container)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        Write-Output "Created dir: $dir"
    }
}

# 2. AGENTS.md
$agentsMd = @'
# AGENTS.md — Gumroad Autonomous Operations Router

## System Architecture
This workspace operates as a 5-stage closed loop using Interpretable Context Methodology (ICM).
Every execution MUST read `CONTEXT.md` first, load ONLY the workflow file for the active stage, and write all artifacts into a new timestamped directory under `runs/`.

## Stage Routing Table

| Trigger / Intent | Active Workflow | Required Inputs | Mandatory Outputs in `runs/<id>/` |
| :--- | :--- | :--- | :--- |
| Discover ideas, score niches, draft brief | `.agent/workflows/01-concept.md` | `CONTEXT.md`, `catalog/registry.json`, latest `04-monitor` run | `reasoning.md`, `output/brief.md`, `status.json` |
| Build product files, cover, sales copy | `.agent/workflows/02-create.md` | `CONTEXT.md`, `catalog/products/<slug>/brief.md`, `.agent/rules/qa-standards.md` | `output/bundle/*`, `output/qa-report.json`, `status.json` |
| Push or update listing on Gumroad | `.agent/workflows/03-publish.md` | `CONTEXT.md`, verified `02-create` run, `catalog/products/<slug>/spec.json` | `output/cli-log.json`, updated `catalog/registry.json`, `status.json` |
| Pull sales, refunds, payouts, subscribers | `.agent/workflows/04-monitor.md` | `CONTEXT.md`, `catalog/registry.json` | `output/telemetry.json`, `output/report.md`, `status.json` |
| Diagnose metrics, propose copy/price/rule edits | `.agent/workflows/05-improve.md` | `CONTEXT.md`, latest `04-monitor` run, `catalog/products/<slug>/changelog.md` | `reasoning.md`, `output/proposals.patch`, `status.json` |

## Global Execution Laws
1. **No In-Place Mutation Without a Run Folder:** Never modify `catalog/` or `CONTEXT.md` without first creating `runs/YYYY-MM-DDTHH-MM-<stage>-<slug>/` and logging `input.json`.
2. **CLI Determinism:** Always invoke `gumroad` with `--json` and `--no-input` (and `--jq` when filtering) so raw API responses are preserved verbatim in `output/cli-log.json` or `output/raw/`.
3. **Authentication Hygiene:** Never hardcode tokens. Expect `GUMROAD_ACCESS_TOKEN` in the environment or use the configured `gumroad mcp` server.
4. **Gate Enforcement:** If an action triggers a Human-in-the-Loop condition in `CONTEXT.md`, write `"state": "AWAITING_APPROVAL"` in `status.json` and halt immediately.
'@
Write-WorkspaceFile -RelativePath "AGENTS.md" -Content $agentsMd

# 3. CONTEXT.md
$contextMd = @'
# CONTEXT.md — Business Constitution & Operational Guardrails

## 1. Niche & Product Scope
- **Target Buyer:** Solo developers, technical managers, and indie creators.
- **Allowed Formats:** Digital downloads only (Markdown/PDF playbooks, CLI starter kits, JSON/CSV datasets, prompt/skill packs, static templates).
- **Prohibited Categories:** Medical, legal, or financial advice; copyrighted/scraped third-party assets; anything requiring ongoing 1:1 human consulting.
- **Support Ceiling:** Every product must be self-serve with a `README.md` or quickstart guide so buyer support stays under 15 minutes/week.

## 2. Pricing & Offer Rules
- **Price Floor / Ceiling:** Minimum `$9`, Maximum `$79` for standalone products; Bundles up to `$149`.
- **Allowed Price Points:** `$9`, `$19`, `$29`, `$49`, `$79` standalone; `$49`, `$79`, `$99`, `$149` for bundles.
- **Discount Cap:** Automated offer codes (`gumroad offercodes`) may not exceed `30%` off or run longer than `7 days`.
- **Licensing:** Enable Gumroad license keys (`licenses`) ONLY on `software` SKUs; disable on static documents, templates, and datasets.

## 3. Quality & Brand Standards
- **Voice:** Direct, pragmatic, zero fluff, concrete examples over abstract claims.
- **No Unverified Claims:** Never promise specific income, traffic, or ROI figures in Gumroad descriptions.
- **Bundle Completeness:** Every `02-create` run must pass `scripts/validate-bundle.ps1` (zero broken links, non-empty deliverable, cover/README present, description <= 4,000 chars).

## 4. Human-in-the-Loop Approval Gates (HARD STOPS)
Agents MUST halt and set `status.json` to `AWAITING_APPROVAL` before executing any of the following:
1. **First Live Publish:** Enabling (`products enable`) a brand-new product SKU for the first time.
2. **Price Changes > 20%:** Any upward or downward price adjustment exceeding 20% of the current listed price.
3. **Refunds & Disputes:** Any `gumroad sales refund` action without `--dry-run` and an explicit approval record.
4. **Constitution Edits:** Any `05-improve` proposal that modifies `CONTEXT.md` or `.agent/rules/*`.
5. **Catalog Retirement:** Disabling or unpublishing an existing product with historical sales.

## 5. Self-Improvement Boundaries (`05-improve`)
- **Minimum Sample Size:** Do not propose copy or price changes until a SKU has at least `100` product views or `14` days live.
- **One Variable per Cycle:** Change either sales copy OR price/offer-code in a single iteration—never both simultaneously.
- **Rollback Rule:** If conversion drops by more than `25%` over the next 7-day window, revert to the prior `changelog.md` state automatically.
'@
Write-WorkspaceFile -RelativePath "CONTEXT.md" -Content $contextMd

# 4. Rules (.agent/rules/*)
$gumroadCliRule = @'
# Rule: Gumroad CLI & MCP Execution Standards

## 1. Non-Interactive & Structured Output
- Every CLI invocation MUST pass `--json` and `--no-input` so responses are machine-parseable and never block waiting for a TTY prompt.
- Use `--jq "<filter>"` on list/summary commands when extracting narrow fields, while preserving raw responses inside `runs/<id>/output/raw/` or `runs/<id>/output/cli-log.json`.
- Treat any non-zero exit code as an immediate stage failure.

## 2. Authentication & Secrets
- Never hardcode, echo, or commit `GUMROAD_ACCESS_TOKEN` or seller credentials into `runs/`, `catalog/`, or `reasoning.md`.
- Verify seller authentication with `gumroad auth status --json --no-input` before running read/write operations.
- Apply `CONTEXT.md` Section 4 approval gates consistently when using `gumroad mcp`.

## 3. Rate Pacing & Pagination
- On bulk endpoints (`gumroad sales list --all`, `gumroad subscribers list --all`), pass `--page-delay 200ms` (or slower if rate-limited).
- Use `--from YYYY-MM-DD` and `--to YYYY-MM-DD` when scoping incremental windows.

## 4. Safe Mutation & Dry-Run Protocol
- Run `--dry-run` first when testing new offer codes, webhook subscriptions, or product updates.
- Inspect `.sanitization_report` on live create/update responses because `--dry-run` validates locally without server-side sanitization.
'@
Write-WorkspaceFile -RelativePath ".agent/rules/gumroad-cli.md" -Content $gumroadCliRule

$qaStandardsRule = @'
# Rule: Deliverable & Listing QA Standards

## 1. Bundle Structure & Completeness
- Every `02-create` run must output `runs/<id>/output/bundle/` containing:
  - `deliverable/` with at least one non-empty primary product file.
  - `deliverable/README.md` with quickstart steps and troubleshooting notes.
  - `listing.md` containing title, hook, bulleted buyer outcomes, and included items.
  - `assets/` for cover/preview visuals when required by `spec.json`.

## 2. Syntax, Schema & Link Integrity
- All JSON, YAML, Markdown, CSV, and script files in `deliverable/` must parse cleanly.
- Validate `spec.json` against `schemas/product-spec.schema.json` before advancing to `03-publish`.
- Verify internal paths referenced in `README.md` exist in `deliverable/`.

## 3. Content & Brand Guardrails (`CONTEXT.md` Section 3)
- Fail QA if any text file contains `TODO`, `TBD`, `FIXME`, `REPLACE_ME`, `INSERT_HERE`, or dummy keys.
- Enforce `listing.md` length `<= 4,000` characters.
- Reject unverified income, traffic, or ROI claims.

## 4. Automated Gate Requirement
- Run `scripts/validate-bundle.ps1 -RunDir <run-dir>` and require exit code `0` and `"passed": true` in `output/qa-report.json`.
'@
Write-WorkspaceFile -RelativePath ".agent/rules/qa-standards.md" -Content $qaStandardsRule

# 5. Workflows (.agent/workflows/*)
$wf01 = @'
# Workflow 01: Product Concept & Validation

## Objective
Generate a validated digital product brief and draft `spec.json` that obey `CONTEXT.md` and avoid overlapping existing SKUs in `catalog/registry.json`.

## Required Inputs
- `CONTEXT.md`
- `catalog/registry.json`
- `catalog/pricing-tiers.json`
- Latest `04-monitor` run (`output/telemetry.json` and `output/report.md`), if available

## Steps
1. Record input parameters in `input.json`.
2. Check `catalog/registry.json` and recent `04-monitor` telemetry for buyer gaps, refund/support signals, or bundle opportunities.
3. Score up to 3 candidate concepts (1–5) across Pain Urgency, Fast Time-to-Value, Low Support Burden, and Format/Guardrail Fit.
4. Write scoring rationale to `reasoning.md`, `output/brief.md` (from `templates/product-brief.template.md`), and `output/draft-spec.json` (`status: "draft"`).
5. Write `"state": "PASSED"` (or `"FAILED"`) to `status.json`.
'@
Write-WorkspaceFile -RelativePath ".agent/workflows/01-concept.md" -Content $wf01

$wf02 = @'
# Workflow 02: Product Creation & Packaging

## Objective
Build the deliverable bundle, listing copy, and assets for a product slug, then pass `scripts/validate-bundle.ps1`.

## Required Inputs
- `CONTEXT.md`
- `.agent/rules/qa-standards.md`
- `catalog/products/<slug>/brief.md`
- `catalog/products/<slug>/spec.json` (or `draft-spec.json` from `01-concept`)

## Steps
1. Generate `output/bundle/deliverable/` (including `README.md`), `output/bundle/listing.md`, and `output/bundle/assets/`.
2. Run `scripts/validate-bundle.ps1 -RunDir <run-dir>` and capture `output/qa-report.json`.
3. Document implementation notes in `reasoning.md`.
4. Set `status.json` state to `"PASSED"` only if `qa-report.json` has `"passed": true`; otherwise set `"FAILED"`.
'@
Write-WorkspaceFile -RelativePath ".agent/workflows/02-create.md" -Content $wf02

$wf03 = @'
# Workflow 03: Publish & Catalog Sync

## Objective
Stage or update a Gumroad product via CLI/MCP from a `PASSED` `02-create` bundle and sync `catalog/registry.json`.

## Required Inputs
- `CONTEXT.md`
- `.agent/rules/gumroad-cli.md`
- Verified `02-create` run (`status.json` state `"PASSED"` and `output/qa-report.json`)
- `catalog/products/<slug>/spec.json` and `catalog/registry.json`

## Steps
1. Verify `spec.json` against `schemas/product-spec.schema.json` and `CONTEXT.md` Section 2.
2. Check `catalog/registry.json` for an existing `gumroad_product_id`; inspect or create/update via `gumroad` CLI / `gumroad mcp` (`--json --no-input`).
3. If this SKU is being enabled for the first time without approval, halt with `"state": "AWAITING_APPROVAL"` in `status.json`.
4. Save CLI/MCP output to `output/cli-log.json` and update `catalog/registry.json`.
'@
Write-WorkspaceFile -RelativePath ".agent/workflows/03-publish.md" -Content $wf03

$wf04 = @'
# Workflow 04: Monitoring & Telemetry

## Objective
Pull Gumroad sales, summary, product, and account data into `output/raw/` and `output/telemetry.json`, then write `output/report.md`.

## Required Inputs
- `CONTEXT.md`
- `.agent/rules/gumroad-cli.md`
- `catalog/registry.json`
- `templates/telemetry-report.template.md`

## Steps
1. Execute `scripts/sync-telemetry.ps1 -RunDir <run-dir>` to populate `output/raw/` and `output/telemetry.json`.
2. Render `output/report.md` using `templates/telemetry-report.template.md`, flagging unmapped IDs, refund spikes, and rollback triggers.
3. Set `status.json` state to `"PASSED"` on success or `"FAILED"` on error.
'@
Write-WorkspaceFile -RelativePath ".agent/workflows/04-monitor.md" -Content $wf04

$wf05 = @'
# Workflow 05: Self-Improvement & Controlled Iteration

## Objective
Diagnose SKU and pipeline performance from telemetry and propose bounded, single-variable improvements under `CONTEXT.md` guardrails.

## Required Inputs
- `CONTEXT.md`
- Latest `04-monitor` run (`output/telemetry.json` and `output/report.md`)
- `catalog/registry.json`, `catalog/pricing-tiers.json`, and target SKU `spec.json` / `changelog.md`

## Steps
1. Check for rollback triggers (> 25% conversion drop over 7 days post-change) and sample size thresholds (`CONTEXT.md` Section 5).
2. Diagnose root cause (Offer/Pricing/Copy, Product/Fulfillment, or Pipeline/Context) using one variable per SKU cycle.
3. Write rationale to `reasoning.md`, diffs to `output/proposals.patch`, and structured changes to `output/changes.json`.
4. If any change triggers a `CONTEXT.md` Section 4 hard stop, set `status.json` to `"AWAITING_APPROVAL"`.
'@
Write-WorkspaceFile -RelativePath ".agent/workflows/05-improve.md" -Content $wf05

# 6. Templates (templates/*)
$briefTemplate = @'
# Product Brief: {{PRODUCT_TITLE}}

- **Slug:** `{{slug}}`
- **Version:** `0.1.0`
- **Proposed Tier / Price:** `{{tier_id}}` (`${{price_usd}}` USD)
- **Product Type:** `document | template | dataset | software`
- **License Key Required:** `true | false`
- **Target Buyer:** {{Specific buyer role and workflow}}

## 1. Problem Statement & Pain Urgency
{{Concrete problem and why current options fall short.}}

## 2. Core Promise & Time-to-Value
- **Primary Outcome:** {{Expected result}}
- **Time-to-Value:** {{e.g., 15-30 minutes}}
- **Support Ceiling Check:** {{How self-serve documentation keeps support under 15 min/week}}

## 3. Deliverable Manifest
| Relative Path | Format | Purpose |
| :--- | :--- | :--- |
| `deliverable/README.md` | Markdown | Quickstart and troubleshooting |
| `deliverable/{{primary-file}}` | `{{format}}` | Core product asset |
| `assets/cover.png` | PNG | Listing cover image |

## 4. Positioning & Listing Hooks
- **Headline Hook:** {{Direct value statement without unverified income/ROI claims}}
- **Key Bullet Outcomes:**
  - {{Outcome 1}}
  - {{Outcome 2}}
- **Launch Offer Code (Optional):** `{{CODE_OR_NONE}}`

## 5. Rubric Score (`01-concept`)
| Criterion | Score (1-5) | Notes |
| :--- | :---: | :--- |
| Pain Urgency | {{X}} | {{Notes}} |
| Fast Time-to-Value | {{X}} | {{Notes}} |
| Low Support Burden | {{X}} | {{Notes}} |
| Format & Guardrail Fit | {{X}} | {{Notes}} |
'@
Write-WorkspaceFile -RelativePath "templates/product-brief.template.md" -Content $briefTemplate

$telemetryTemplate = @'
# Gumroad Telemetry Report — {{WINDOW_LABEL}}

- **Run ID:** `{{run_id}}`
- **Synced At (UTC):** `{{synced_at_utc}}`
- **Grouping Interval:** `{{group_by}}`

## 1. Storewide Snapshot
| Metric | Value | Notes |
| :--- | :---: | :--- |
| **Gross Sales** | `${{gross_usd}}` | Before fees/refunds |
| **Net Revenue** | `${{net_usd}}` | From `gumroad sales summary` |
| **Total Orders** | `{{total_orders}}` | Orders in sync set |
| **Refunded Orders** | `{{refunded_orders}}` | Full or partial refunds |

## 2. Per-SKU Performance
| Slug | Gumroad ID | Status | Price | Orders | Refunds | Gross Sales |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: |
| `{{slug}}` | `{{gumroad_product_id}}` | `{{status}}` | `${{price}}` | `{{orders}}` | `{{refunds}}` | `${{gross}}` |

## 3. Anomalies & Follow-Ups
- **Unmapped Product IDs:** `{{unmapped_product_ids}}`
- **Recommended `05-improve` Actions:** {{Summary of next single-variable experiments or rollbacks}}
'@
Write-WorkspaceFile -RelativePath "templates/telemetry-report.template.md" -Content $telemetryTemplate

# 7. Schemas (schemas/*)
$registrySchema = @'
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://icm.local/schemas/registry.schema.json",
  "title": "ICM Gumroad Catalog Registry",
  "type": "object",
  "required": ["schema_version", "updated_at_utc", "products"],
  "additionalProperties": false,
  "properties": {
    "schema_version": { "type": "string", "const": "1.0.0" },
    "updated_at_utc": { "type": "string", "format": "date-time" },
    "products": {
      "type": "array",
      "items": {
        "type": "object",
        "required": [
          "slug",
          "gumroad_product_id",
          "permalink",
          "status",
          "published_version",
          "last_synced_at"
        ],
        "additionalProperties": false,
        "properties": {
          "slug": { "type": "string", "pattern": "^[a-z0-9]+(?:-[a-z0-9]+)*$" },
          "gumroad_product_id": { "type": ["string", "null"] },
          "permalink": { "type": ["string", "null"] },
          "status": { "type": "string", "enum": ["draft", "staged", "published", "retired"] },
          "published_version": { "type": ["string", "null"], "pattern": "^\\d+\\.\\d+\\.\\d+$" },
          "last_synced_at": { "type": ["string", "null"], "format": "date-time" }
        }
      }
    }
  }
}
'@
Write-WorkspaceFile -RelativePath "schemas/registry.schema.json" -Content $registrySchema

$tiersSchema = @'
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://icm.local/schemas/pricing-tiers.schema.json",
  "title": "ICM Pricing Tiers and Offer Caps",
  "type": "object",
  "required": ["schema_version", "currency", "standalone", "bundles", "offer_code_rules"],
  "additionalProperties": false,
  "properties": {
    "schema_version": { "type": "string", "const": "1.0.0" },
    "currency": { "type": "string", "const": "USD" },
    "standalone": {
      "type": "object",
      "required": ["min_price_cents", "max_price_cents", "allowed_price_cents", "tiers"],
      "additionalProperties": false,
      "properties": {
        "min_price_cents": { "type": "integer", "minimum": 100 },
        "max_price_cents": { "type": "integer", "minimum": 100 },
        "allowed_price_cents": { "type": "array", "items": { "type": "integer", "minimum": 100 }, "minItems": 1 },
        "tiers": {
          "type": "array",
          "items": {
            "type": "object",
            "required": ["tier_id", "price_cents", "format_scope", "license_allowed"],
            "additionalProperties": false,
            "properties": {
              "tier_id": { "type": "string" },
              "price_cents": { "type": "integer", "minimum": 100 },
              "format_scope": { "type": "string" },
              "license_allowed": { "type": "boolean" }
            }
          }
        }
      }
    },
    "bundles": {
      "type": "object",
      "required": ["max_price_cents", "allowed_price_cents"],
      "additionalProperties": false,
      "properties": {
        "max_price_cents": { "type": "integer", "minimum": 100 },
        "allowed_price_cents": { "type": "array", "items": { "type": "integer", "minimum": 100 }, "minItems": 1 }
      }
    },
    "offer_code_rules": {
      "type": "object",
      "required": ["max_discount_percent", "max_duration_days"],
      "additionalProperties": false,
      "properties": {
        "max_discount_percent": { "type": "integer", "minimum": 1, "maximum": 100 },
        "max_duration_days": { "type": "integer", "minimum": 1 }
      }
    }
  }
}
'@
Write-WorkspaceFile -RelativePath "schemas/pricing-tiers.schema.json" -Content $tiersSchema

$specSchema = @'
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://icm.local/schemas/product-spec.schema.json",
  "title": "ICM Product Specification",
  "type": "object",
  "required": [
    "schema_version",
    "slug",
    "version",
    "status",
    "title",
    "tier_id",
    "product_type",
    "price_cents",
    "currency",
    "require_license",
    "tags",
    "deliverables",
    "active_offer_code"
  ],
  "additionalProperties": false,
  "properties": {
    "schema_version": { "type": "string", "const": "1.0.0" },
    "slug": { "type": "string", "pattern": "^[a-z0-9]+(?:-[a-z0-9]+)*$" },
    "version": { "type": "string", "pattern": "^\\d+\\.\\d+\\.\\d+$" },
    "status": { "type": "string", "enum": ["draft", "staged", "published", "retired"] },
    "title": { "type": "string", "minLength": 5, "maxLength": 100 },
    "tier_id": { "type": "string" },
    "product_type": { "type": "string", "enum": ["document", "template", "dataset", "software"] },
    "price_cents": { "type": "integer", "enum": [900, 1900, 2900, 4900, 7900, 9900, 14900] },
    "currency": { "type": "string", "const": "USD" },
    "require_license": { "type": "boolean" },
    "tags": { "type": "array", "items": { "type": "string", "minLength": 2, "maxLength": 30 }, "minItems": 1, "maxItems": 5 },
    "deliverables": {
      "type": "array",
      "minItems": 1,
      "items": {
        "type": "object",
        "required": ["relative_path", "format", "description"],
        "additionalProperties": false,
        "properties": {
          "relative_path": { "type": "string" },
          "format": { "type": "string" },
          "description": { "type": "string" }
        }
      }
    },
    "active_offer_code": {
      "type": ["object", "null"],
      "required": ["code", "discount_percent", "duration_days"],
      "additionalProperties": false,
      "properties": {
        "code": { "type": "string", "pattern": "^[A-Z0-9]{4,16}$" },
        "discount_percent": { "type": "integer", "minimum": 5, "maximum": 30 },
        "duration_days": { "type": "integer", "minimum": 1, "maximum": 7 }
      }
    }
  },
  "allOf": [
    {
      "if": { "properties": { "require_license": { "const": true } } },
      "then": { "properties": { "product_type": { "const": "software" } } }
    }
  ]
}
'@
Write-WorkspaceFile -RelativePath "schemas/product-spec.schema.json" -Content $specSchema

# 8. Starter Catalog JSONs
$nowUtc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")

$registryJson = @"
{
  "schema_version": "1.0.0",
  "updated_at_utc": "$nowUtc",
  "products": []
}
"@
Write-WorkspaceFile -RelativePath "catalog/registry.json" -Content $registryJson

$tiersJson = @'
{
  "schema_version": "1.0.0",
  "currency": "USD",
  "standalone": {
    "min_price_cents": 900,
    "max_price_cents": 7900,
    "allowed_price_cents": [900, 1900, 2900, 4900, 7900],
    "tiers": [
      {
        "tier_id": "micro-guide",
        "price_cents": 900,
        "format_scope": "Single checklist, cheat sheet, or prompt pack",
        "license_allowed": false
      },
      {
        "tier_id": "playbook",
        "price_cents": 1900,
        "format_scope": "Structured Markdown/PDF playbook with templates",
        "license_allowed": false
      },
      {
        "tier_id": "starter-kit",
        "price_cents": 2900,
        "format_scope": "Reference repo, schemas, or static site starter",
        "license_allowed": true
      },
      {
        "tier_id": "cli-toolkit",
        "price_cents": 4900,
        "format_scope": "Compiled CLI utility, IDE plugin, or automation suite",
        "license_allowed": true
      },
      {
        "tier_id": "pro-suite",
        "price_cents": 7900,
        "format_scope": "Multi-tool workflow suite with full source and schemas",
        "license_allowed": true
      }
    ]
  },
  "bundles": {
    "max_price_cents": 14900,
    "allowed_price_cents": [4900, 7900, 9900, 14900]
  },
  "offer_code_rules": {
    "max_discount_percent": 30,
    "max_duration_days": 7
  }
}
'@
Write-WorkspaceFile -RelativePath "catalog/pricing-tiers.json" -Content $tiersJson

Write-Output "ICM workspace initialization complete at: $resolvedRoot"
