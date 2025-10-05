# AMBARI EMR CLEANUP WRAPPER
# Usage: .\cleanup.ps1 -Environment dev|prod [additional parameters]

param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("dev", "prod")]
    [string]$Environment,
    
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Help
)

if ($Help) {
    Write-Host @"
AMBARI EMR CLEANUP SCRIPT

USAGE:
    .\cleanup.ps1 -Environment <dev|prod> [-DryRun] [-Force]

PARAMETERS:
    -Environment    Target environment (dev or prod) - REQUIRED
    -DryRun        Show what would be deleted without actually deleting
    -Force         Skip confirmation prompts (DANGEROUS!)
    -Help          Show this help message

EXAMPLES:
    .\cleanup.ps1 -Environment dev -DryRun
    .\cleanup.ps1 -Environment dev
    .\cleanup.ps1 -Environment prod -Force

DESCRIPTION:
    Completely removes all infrastructure for the specified environment.
    This includes:
    
    - EMR clusters and associated resources
    - EC2 instances (bastion, etc.)
    - S3 buckets and contents
    - RDS databases
    - VPC and networking components
    - IAM roles and policies
    - CloudWatch logs
    
    WARNING: This action is IRREVERSIBLE!
    
    PRODUCTION WARNING:
    Extra confirmation is required for prod environment cleanup.

"@ -ForegroundColor Cyan
    exit 0
}

Write-Host "====================================================" -ForegroundColor Red
Write-Host "AMBARI EMR CLEANUP - $($Environment.ToUpper()) ENVIRONMENT" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red
Write-Host ""

# Get project root (parent of bin folder)
$ProjectRoot = Split-Path $PSScriptRoot -Parent
Write-Host "Project root: $ProjectRoot" -ForegroundColor Gray
Set-Location $ProjectRoot

if ($Environment -eq "prod" -and -not $Force) {
    Write-Host "WARNING: You are about to cleanup PRODUCTION environment!" -ForegroundColor Red
    Write-Host "This will PERMANENTLY DELETE all production infrastructure!" -ForegroundColor Red
    Write-Host ""
    
    $ProdConfirm1 = Read-Host "Type 'DELETE PRODUCTION' to confirm"
    if ($ProdConfirm1 -ne "DELETE PRODUCTION") {
        Write-Host "Cleanup cancelled - confirmation text did not match" -ForegroundColor Yellow
        exit 0
    }
    
    $ProdConfirm2 = Read-Host "Are you absolutely sure? Type 'YES' to proceed"
    if ($ProdConfirm2 -ne "YES") {
        Write-Host "Cleanup cancelled" -ForegroundColor Yellow
        exit 0
    }
}

# Load environment configuration
$ConfigPath = "scripts\environments\$Environment\config.ps1"
if (-not (Test-Path $ConfigPath)) {
    Write-Host "ERROR: Configuration file not found: $ConfigPath" -ForegroundColor Red
    Write-Host "Available environments: dev, prod" -ForegroundColor Yellow
    exit 1
}

Write-Host "Loading $Environment environment configuration..." -ForegroundColor Yellow
$Config = & $ConfigPath

if (-not $Config) {
    Write-Host "ERROR: Failed to load configuration from: $ConfigPath" -ForegroundColor Red
    exit 1
}

Write-Host "Environment: $($Config.Environment)" -ForegroundColor Red
Write-Host "Region: $($Config.Region)" -ForegroundColor Red
Write-Host "Key Pair: $($Config.KeyPairName)" -ForegroundColor Red
Write-Host "S3 Bucket: $($Config.S3BucketName)" -ForegroundColor Red
Write-Host ""

if ($DryRun) {
    Write-Host "DRY RUN MODE - No resources will be deleted" -ForegroundColor Yellow
    Write-Host ""
} else {
    if (-not $Force) {
        $FinalConfirm = Read-Host "This will DELETE ALL $($Environment.ToUpper()) infrastructure. Continue? (y/N)"
        if ($FinalConfirm -ne "y" -and $FinalConfirm -ne "Y") {
            Write-Host "Cleanup cancelled" -ForegroundColor Yellow
            exit 0
        }
    }
}

# Call the core cleanup script with environment configuration
$CoreScriptPath = "scripts\core\cleanup.ps1"
if (-not (Test-Path $CoreScriptPath)) {
    Write-Host "ERROR: Core cleanup script not found: $CoreScriptPath" -ForegroundColor Red
    exit 1
}

Write-Host "Executing core cleanup script..." -ForegroundColor Red
Write-Host ""

# Pass parameters to core script
$CoreParams = @{
    Config = $Config
}

if ($DryRun) { $CoreParams.DryRun = $true }
if ($Force) { $CoreParams.Force = $true }

& $CoreScriptPath @CoreParams