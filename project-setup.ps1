<#
.SYNOPSIS
    Initializes an ICM stage run folder, records input.json, enforces preconditions/gates,
    executes deterministic stage checks, and writes status.json.
.PARAMETER Stage
    ICM stage identifier: 01-concept, 02-create, 03-publish, 04-monitor, or 05-improve.
.PARAMETER Slug
    Target product slug (or 'all' / 'system' for storewide runs).
.PARAMETER PrevRunDir
    Optional path to the upstream run directory (e.g., 02-create run for 03-publish, or 04-monitor run for 05-improve).
.PARAMETER ApproveGate
    Explicit human approval flag to clear an AWAITING_APPROVAL gate for the current run.
.PARAMETER TriggeredBy
    Execution source label (default: manual; e.g., schedule, antigravity-agent).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("01-concept", "02-create", "03-publish", "04-monitor", "05-improve")]
    [string]$Stage,

    [Parameter(Mandatory = $true)]
    [ValidatePattern("^[a-z0-9]+(?:-[a-z0-9]+)*$")]
    [string]$Slug,

    [string]$PrevRunDir = "",

    [switch]$ApproveGate,

    [string]$TriggeredBy = "manual"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# 1. Create timestamped run folder: runs/YYYY-MM-DDTHH-MM-<stage>-<slug>/
$timestamp = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH-mm")
$runId     = "$timestamp-$Stage-$Slug"
$runDir    = Join-Path "runs" $runId
$outputDir = Join-Path $runDir "output"

New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

# 2. Resolve required inputs for the active stage
$workflowMap = @{
    "01-concept" = ".agent/workflows/01-concept.md"
    "02-create"  = ".agent/workflows/02-create.md"
    "03-publish" = ".agent/workflows/03-publish.md"
    "04-monitor" = ".agent/workflows/04-monitor.md"
    "05-improve" = ".agent/workflows/05-improve.md"
}

$activeWorkflow = $workflowMap[$Stage]
$contextFile    = "CONTEXT.md"
$registryFile   = "catalog/registry.json"
$tiersFile      = "catalog/pricing-tiers.json"
$productDir     = Join-Path "catalog/products" $Slug
$specFile       = Join-Path $productDir "spec.json"
$briefFile      = Join-Path $productDir "brief.md"

$resolvedInputs = [ordered]@{
    context_md    = (Test-Path $contextFile)
    workflow_md   = (Test-Path $activeWorkflow)
    registry_json = (Test-Path $registryFile)
    tiers_json    = (Test-Path $tiersFile)
    spec_json     = (Test-Path $specFile)
    brief_md      = (Test-Path $briefFile)
    prev_run_dir  = if ([string]::IsNullOrWhiteSpace($PrevRunDir)) { $null } else { $PrevRunDir }
}

# 3. Write input.json
$inputPayload = [ordered]@{
    run_id          = $runId
    stage           = $Stage
    slug            = $Slug
    triggered_by    = $TriggeredBy
    created_at_utc  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    active_workflow = $activeWorkflow
    inputs_present  = $resolvedInputs
}

$inputPath = Join-Path $runDir "input.json"
$inputPayload | ConvertTo-Json -Depth 6 | Set-Content -Path $inputPath -Encoding UTF8

# Helper to persist status.json cleanly
function Write-RunStatus {
    param(
        [ValidateSet("READY_FOR_AGENT", "PASSED", "FAILED", "AWAITING_APPROVAL")]
        [string]$State,
        [string]$Reason,
        [string[]]$GateTriggers = @()
    )

    $statusPayload = [ordered]@{
        run_id          = $runId
        stage           = $Stage
        slug            = $Slug
        state           = $State
        reason          = $Reason
        gate_triggers   = $GateTriggers
        human_approved  = [bool]$ApproveGate
        updated_at_utc  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    }

    $statusPath = Join-Path $runDir "status.json"
    $statusPayload | ConvertTo-Json -Depth 5 | Set-Content -Path $statusPath -Encoding UTF8
    Write-Output "[$runId] State: $State — $Reason"
}

# 4. Validate base files exist
if (-not (Test-Path $contextFile) -or -not (Test-Path $activeWorkflow)) {
    Write-RunStatus -State "FAILED" -Reason "Missing CONTEXT.md or active workflow file ($activeWorkflow)."
    exit 1
}

# 5. Stage-specific precondition checks, deterministic runners, and approval gates
try {
    switch ($Stage) {
        "01-concept" {
            if (-not (Test-Path $registryFile) -or -not (Test-Path $tiersFile)) {
                Write-RunStatus -State "FAILED" -Reason "Missing catalog/registry.json or catalog/pricing-tiers.json."
                exit 1
            }
            Write-RunStatus -State "READY_FOR_AGENT" -Reason "Run initialized. Execute .agent/workflows/01-concept.md."
        }

        "02-create" {
            if (-not (Test-Path $briefFile) -or -not (Test-Path $specFile)) {
                Write-RunStatus -State "FAILED" -Reason "Missing brief.md or spec.json for slug '$Slug'."
                exit 1
            }

            # If agent has already populated output/bundle/, run automated QA immediately
            $bundlePath = Join-Path $outputDir "bundle"
            if (Test-Path $bundlePath) {
                & "scripts/validate-bundle.ps1" -RunDir $runDir
                if ($LASTEXITCODE -ne 0) {
                    Write-RunStatus -State "FAILED" -Reason "Bundle failed scripts/validate-bundle.ps1 QA checks."
                    exit 1
                }
                Write-RunStatus -State "PASSED" -Reason "Bundle validated cleanly via scripts/validate-bundle.ps1."
            }
            else {
                Write-RunStatus -State "READY_FOR_AGENT" -Reason "Run initialized. Generate output/bundle/ per 02-create.md, then re-run QA."
            }
        }

        "03-publish" {
            if ([string]::IsNullOrWhiteSpace($PrevRunDir) -or -not (Test-Path (Join-Path $PrevRunDir "status.json"))) {
                Write-RunStatus -State "FAILED" -Reason "03-publish requires -PrevRunDir pointing to a PASSED 02-create run."
                exit 1
            }

            $prevStatus = Get-Content -Path (Join-Path $PrevRunDir "status.json") -Raw | ConvertFrom-Json
            if ($prevStatus.state -ne "PASSED") {
                Write-RunStatus -State "FAILED" -Reason "Upstream run '$PrevRunDir' state is '$($prevStatus.state)', expected 'PASSED'."
                exit 1
            }

            if (-not (Test-Path $specFile)) {
                Write-RunStatus -State "FAILED" -Reason "Missing spec.json for slug '$Slug'."
                exit 1
            }

            # Check CONTEXT.md Section 4 Gate 1: First Live Publish
            $isNewSku = $true
            if (Test-Path $registryFile) {
                $registry = Get-Content -Path $registryFile -Raw | ConvertFrom-Json
                $match = @($registry.products | Where-Object { $_.slug -eq $Slug })
                if ($match.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$match[0].gumroad_product_id) -and $match[0].status -eq "published") {
                    $isNewSku = $false
                }
            }

            if ($isNewSku -and -not $ApproveGate) {
                Write-RunStatus `
                    -State "AWAITING_APPROVAL" `
                    -Reason "CONTEXT.md Section 4 Gate 1: First live publish of '$Slug' requires -ApproveGate." `
                    -GateTriggers @("FIRST_LIVE_PUBLISH")
                exit 2
            }

            Write-RunStatus -State "READY_FOR_AGENT" -Reason "Preconditions and gates cleared. Execute .agent/workflows/03-publish.md."
        }

        "04-monitor" {
            & "scripts/sync-telemetry.ps1" -RunDir $runDir -RegistryPath $registryFile
            if ($LASTEXITCODE -ne 0) {
                Write-RunStatus -State "FAILED" -Reason "scripts/sync-telemetry.ps1 exited with code $LASTEXITCODE."
                exit 1
            }
            Write-RunStatus -State "PASSED" -Reason "Telemetry synced to output/telemetry.json. Render output/report.md if needed."
        }

        "05-improve" {
            if ([string]::IsNullOrWhiteSpace($PrevRunDir) -or -not (Test-Path (Join-Path $PrevRunDir "output/telemetry.json"))) {
                Write-RunStatus -State "FAILED" -Reason "05-improve requires -PrevRunDir pointing to a 04-monitor run with output/telemetry.json."
                exit 1
            }

            if (-not $ApproveGate) {
                Write-RunStatus -State "READY_FOR_AGENT" -Reason "Run initialized. Diagnose telemetry and halt with AWAITING_APPROVAL if any CONTEXT.md Section 4 gate is triggered."
            }
            else {
                Write-RunStatus -State "READY_FOR_AGENT" -Reason "Human approval flag set; agent may apply approved non-destructive proposals."
            }
        }
    }
}
catch {
    Write-RunStatus -State "FAILED" -Reason $_.Exception.Message
    exit 1
}
