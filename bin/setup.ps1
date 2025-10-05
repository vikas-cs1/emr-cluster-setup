# AMBARI EMR SETUP WRAPPER
# Usage: .\setup.ps1 -Environment dev|prod [additional parameters]

param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("dev", "prod")]
    [string]$Environment,
    
    [string]$Username = "",
    
    [switch]$Help
)

if ($Help) {
    Write-Host @"
AMBARI EMR SETUP SCRIPT

USAGE:
    .\setup.ps1 -Environment <dev|prod> [-Username <username>]

PARAMETERS:
    -Environment    Target environment (dev or prod) - REQUIRED
    -Username       IAM username to create (optional)
    -Help          Show this help message

EXAMPLES:
    .\setup.ps1 -Environment dev
    .\setup.ps1 -Environment prod -Username "my-user"

DESCRIPTION:
    Creates IAM user, policy, and EC2 key pair for the specified environment.
    Each environment has its own configuration and resource naming.
    
    DEV Environment:
    - Uses dev-specific naming (ambari-emr-dev-key, etc.)
    - Smaller instance types and counts
    - Cost optimization enabled
    
    PROD Environment:  
    - Uses prod-specific naming (ambari-emr-prod-key, etc.)
    - Larger, more reliable instance types
    - Enhanced monitoring and backup

"@ -ForegroundColor Cyan
    exit 0
}

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AMBARI EMR SETUP - $($Environment.ToUpper()) ENVIRONMENT" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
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

# Override username if provided
if ($Username) {
    $Config.DefaultUsername = $Username
}

Write-Host "Environment: $($Config.Environment)" -ForegroundColor Green
Write-Host "Region: $($Config.Region)" -ForegroundColor Green
Write-Host "Key Pair: $($Config.KeyPairName)" -ForegroundColor Green
Write-Host "S3 Bucket: $($Config.S3BucketName)" -ForegroundColor Green
Write-Host ""

# Call the core setup script with environment configuration
$CoreScriptPath = "scripts\core\setup.ps1"
if (-not (Test-Path $CoreScriptPath)) {
    Write-Host "ERROR: Core setup script not found: $CoreScriptPath" -ForegroundColor Red
    exit 1
}

Write-Host "Executing core setup script..." -ForegroundColor Yellow
Write-Host ""

# Pass the configuration object to the core script
& $CoreScriptPath -Config $Config