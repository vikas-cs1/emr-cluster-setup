# Recreate Bastion Host
# This script forces recreation of the bastion host with the latest configuration

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "RECREATE BASTION HOST" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "This will destroy and recreate the bastion host." -ForegroundColor Yellow
Write-Host "All manual changes to the bastion will be lost." -ForegroundColor Yellow
Write-Host "The bastion will be recreated with the latest Terraform configuration." -ForegroundColor Yellow
Write-Host ""

$Confirm = Read-Host "Type RECREATE to continue"
if ($Confirm -ne "RECREATE") {
    Write-Host "Cancelled" -ForegroundColor Yellow
    exit 0
}

Write-Host ""
Write-Host "Changing to terraform directory..." -ForegroundColor Green
Set-Location "terraform"

Write-Host "Checking if bastion exists..." -ForegroundColor Green
$BastionExists = terraform state list 2>$null | Select-String "module.bastion"

if (-not $BastionExists) {
    Write-Host "ERROR: Bastion not found in Terraform state" -ForegroundColor Red
    Write-Host "Run .\ambari-emr-deploy.ps1 first to create the bastion" -ForegroundColor Yellow
    Set-Location ".."
    exit 1
}

Write-Host "Bastion found in state" -ForegroundColor Green
Write-Host ""

Write-Host "Tainting bastion instance for recreation..." -ForegroundColor Yellow
terraform taint 'module.bastion[0].aws_instance.bastion'

if ($LASTEXITCODE -ne 0) {
    Write-Host "ERROR: Failed to taint bastion instance" -ForegroundColor Red
    Set-Location ".."
    exit 1
}

Write-Host ""
Write-Host "Applying bastion recreation..." -ForegroundColor Yellow
Write-Host "This will take 2-3 minutes..." -ForegroundColor Gray
Write-Host ""

# Check if temp deployment file exists, if not use dev tfvars
if (Test-Path "temp_deployment.tfvars") {
    $TfVarsFile = "temp_deployment.tfvars"
} elseif (Test-Path "environments\dev\terraform.tfvars") {
    $TfVarsFile = "environments\dev\terraform.tfvars"
} else {
    Write-Host "ERROR: No terraform.tfvars file found" -ForegroundColor Red
    Set-Location ".."
    exit 1
}

terraform apply -var-file="$TfVarsFile" -auto-approve

if ($LASTEXITCODE -eq 0) {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "BASTION RECREATED SUCCESSFULLY" -ForegroundColor Green
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ""

    Write-Host "Waiting 30 seconds for user-data script to complete..." -ForegroundColor Yellow
    Start-Sleep -Seconds 30

    Write-Host ""
    Write-Host "Getting bastion information..." -ForegroundColor Green
    $BastionIp = terraform output -raw bastion_public_ip 2>$null
    $TrinoUrl = terraform output -raw trino_ui_public_url 2>$null

    Write-Host "Bastion Public IP: $BastionIp" -ForegroundColor Cyan
    Write-Host "Trino UI (Public): $TrinoUrl" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "SSH to bastion: ssh -i ambari-emr-dev-key.pem ec2-user@$BastionIp" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Verify nginx is running: sudo systemctl status nginx" -ForegroundColor Gray
    Write-Host "Check configuration log: cat /var/log/user-data.log" -ForegroundColor Gray

} else {
    Write-Host ""
    Write-Host "ERROR: Bastion recreation failed" -ForegroundColor Red
    Write-Host "Check terraform logs for details" -ForegroundColor Yellow
}

Set-Location ".."
Write-Host ""
