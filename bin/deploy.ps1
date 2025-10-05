# AMBARI EMR DEPLOYMENT WRAPPER  
# Usage: .\deploy.ps1 -Environment dev|prod [additional parameters]

param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("dev", "prod")]
    [string]$Environment,
    
    [switch]$PlanOnly,
    [switch]$AutoApprove,
    [switch]$Help
)

if ($Help) {
    Write-Host @"
AMBARI EMR DEPLOYMENT SCRIPT

USAGE:
    .\deploy.ps1 -Environment <dev|prod> [-PlanOnly] [-AutoApprove]

PARAMETERS:
    -Environment    Target environment (dev or prod) - REQUIRED
    -PlanOnly      Only show what will be deployed, don't apply
    -AutoApprove   Skip confirmation prompts
    -Help          Show this help message

EXAMPLES:
    .\deploy.ps1 -Environment dev
    .\deploy.ps1 -Environment prod -PlanOnly
    .\deploy.ps1 -Environment dev -AutoApprove

DESCRIPTION:
    Deploys EMR infrastructure to the specified environment.
    Each environment uses different configurations:
    
    DEV Environment:
    - Smaller instances (m5.large/xlarge)
    - 2 core nodes, no task nodes by default
    - Spot instances enabled for cost savings
    - Auto-shutdown enabled
    
    PROD Environment:
    - Larger instances (m5.xlarge/2xlarge)
    - 3 core nodes, 2 task nodes
    - On-demand instances for reliability
    - Enhanced monitoring and backup
    - Auto-scaling enabled

"@ -ForegroundColor Cyan
    exit 0
}

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AMBARI EMR DEPLOYMENT - $($Environment.ToUpper()) ENVIRONMENT" -ForegroundColor Cyan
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

Write-Host "Environment: $($Config.Environment)" -ForegroundColor Green
Write-Host "Region: $($Config.Region)" -ForegroundColor Green  
Write-Host "Key Pair: $($Config.KeyPairName)" -ForegroundColor Green
Write-Host "EMR Master Instance: $($Config.EMR.InstanceTypes.Master)" -ForegroundColor Green
Write-Host "EMR Core Instances: $($Config.EMR.InstanceCounts.Core)x $($Config.EMR.InstanceTypes.Core)" -ForegroundColor Green

if ($Config.EMR.InstanceCounts.Task -gt 0) {
    Write-Host "EMR Task Instances: $($Config.EMR.InstanceCounts.Task)x $($Config.EMR.InstanceTypes.Task)" -ForegroundColor Green
}

Write-Host "Features: Hive=$($Config.Features.EnableHive), Bastion=$($Config.Features.EnableBastion), AutoScale=$($Config.Features.EnableAutoScaling)" -ForegroundColor Green
Write-Host ""

# Call the core deployment script with environment configuration  
$CoreScriptPath = "scripts\core\deploy.ps1"
if (-not (Test-Path $CoreScriptPath)) {
    Write-Host "ERROR: Core deployment script not found: $CoreScriptPath" -ForegroundColor Red
    exit 1
}

Write-Host "Executing core deployment script..." -ForegroundColor Yellow
Write-Host ""

# Pass parameters to core script
$CoreParams = @{
    Config = $Config
}

if ($PlanOnly) { $CoreParams.PlanOnly = $true }
if ($AutoApprove) { $CoreParams.AutoApprove = $true }

& $CoreScriptPath @CoreParams