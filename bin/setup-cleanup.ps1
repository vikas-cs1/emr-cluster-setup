# AMBARI SETUP CLEANUP WRAPPER
# Usage: .\setup-cleanup.ps1 -Environment dev|prod [additional parameters]

param(
    [ValidateSet("dev", "prod")]
    [string]$Environment = "",
    
    [string]$Username = "",
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Help
)

if ($Help) {
    Write-Host @"
AMBARI SETUP CLEANUP SCRIPT

USAGE:
    .\setup-cleanup.ps1 -Environment <dev|prod> [-Username <username>] [-DryRun] [-Force]

PARAMETERS:
    -Environment    Target environment (dev or prod) - REQUIRED
    -Username       IAM username to delete (uses config default if not specified)
    -DryRun        Show what would be deleted without actually deleting
    -Force         Skip confirmation prompts (DANGEROUS!)
    -Help          Show this help message

EXAMPLES:
    .\setup-cleanup.ps1 -Environment dev -DryRun
    .\setup-cleanup.ps1 -Environment dev
    .\setup-cleanup.ps1 -Environment prod -Force

DESCRIPTION:
    Removes ALL setup resources for the specified environment:
    
    AWS Resources:
    - IAM User (created by setup.ps1)
    - IAM Policy (created by setup.ps1) 
    - EC2 Key Pair (created by setup.ps1)
    
    Local Files:
    - PEM files (*.pem)
    - user-credentials.json
    - ambari-emr-policy.json
    
    WARNING: This is IRREVERSIBLE!
    After running this, you'll need to run setup.ps1 again to recreate everything.
    
    SAFETY FEATURES:
    - Requires typing 'DELETE SETUP' to confirm (unless -Force used)
    - Dry run mode available to preview changes
    - Environment isolation (dev/prod resources are separate)

"@ -ForegroundColor Cyan
    exit 0
}

# Validate Environment parameter
if (-not $Environment) {
    Write-Host "ERROR: Environment parameter is required" -ForegroundColor Red
    Write-Host "Available environments: dev, prod" -ForegroundColor Yellow
    Write-Host "Use -Help for detailed usage information" -ForegroundColor Yellow
    exit 1
}

Write-Host "====================================================" -ForegroundColor Red
Write-Host "AMBARI SETUP CLEANUP - $($Environment.ToUpper()) ENVIRONMENT" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red
Write-Host ""

# Get project root (parent of bin folder)
$ProjectRoot = Split-Path $PSScriptRoot -Parent
Write-Host "Project root: $ProjectRoot" -ForegroundColor Gray
Set-Location $ProjectRoot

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
Write-Host "Policy: $($Config.PolicyName)" -ForegroundColor Red

if ($Username) {
    Write-Host "IAM User: $Username (override)" -ForegroundColor Red
} else {
    Write-Host "IAM User: $($Config.DefaultUsername) (from config)" -ForegroundColor Red
}

Write-Host ""

if ($Environment -eq "prod" -and -not $Force -and -not $DryRun) {
    Write-Host "WARNING: You are about to cleanup PRODUCTION setup resources!" -ForegroundColor Red
    Write-Host "This will DELETE the production IAM user, key pair, and policies!" -ForegroundColor Red
    Write-Host ""
    
    $ProdConfirm1 = Read-Host "Type 'DELETE PRODUCTION SETUP' to confirm"
    if ($ProdConfirm1 -ne "DELETE PRODUCTION SETUP") {
        Write-Host "Cleanup cancelled - confirmation text did not match" -ForegroundColor Yellow
        exit 0
    }
}

if ($DryRun) {
    Write-Host "DRY RUN MODE - No resources will be deleted" -ForegroundColor Cyan
    Write-Host ""
} else {
    if (-not $Force) {
        Write-Host "This will permanently delete ALL setup resources for $($Environment.ToUpper()):" -ForegroundColor Red
        Write-Host "- IAM User and access keys" -ForegroundColor Red
        Write-Host "- IAM Policy" -ForegroundColor Red  
        Write-Host "- EC2 Key Pair" -ForegroundColor Red
        Write-Host "- Local PEM and credential files" -ForegroundColor Red
        Write-Host ""
        Write-Host "After this cleanup, you will need to run setup.ps1 again!" -ForegroundColor Yellow
        Write-Host ""
    }
}

# Call the core setup cleanup script
$CoreScriptPath = "scripts\core\setup-cleanup.ps1"
if (-not (Test-Path $CoreScriptPath)) {
    Write-Host "ERROR: Core setup cleanup script not found: $CoreScriptPath" -ForegroundColor Red
    exit 1
}

Write-Host "Executing core setup cleanup script..." -ForegroundColor Red
Write-Host ""

# Pass parameters to core script
$CoreParams = @{
    Config = $Config
}

if ($Username) { $CoreParams.Username = $Username }
if ($DryRun) { $CoreParams.DryRun = $true }
if ($Force) { $CoreParams.Force = $true }

& $CoreScriptPath @CoreParams