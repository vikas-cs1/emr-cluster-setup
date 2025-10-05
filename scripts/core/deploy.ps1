# AMBARI EMR DEPLOYMENT
# PowerShell script to deploy EMR infrastructure with external Hive

param(
    [Parameter(Mandatory=$true)]
    [hashtable]$Config,
    
    [switch]$PlanOnly,
    [switch]$AutoApprove
)

# ============================================================
# LOGGING CONFIGURATION
# ============================================================

# Get project root - go up two levels from scripts/core to reach project root
$ScriptRoot = $PSScriptRoot
if (-not $ScriptRoot) {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
}
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent
Write-Host "Project root: $ProjectRoot" -ForegroundColor Gray

# Ensure we're working from project root
Set-Location $ProjectRoot

# Create logs directory in the project root
$LogDir = Join-Path $ProjectRoot "logs"
if (-not (Test-Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

# Generate log file name with timestamp (full path)
$LogFile = Join-Path $LogDir "deployment-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"

# Logging function - writes to both console (high-level) and file (detailed)
function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'SUCCESS', 'WARNING', 'ERROR', 'DETAIL', 'STAGE')]
        [string]$Level = 'INFO',
        [switch]$NoNewLine
    )

    $Timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $LogMessage = "[$Timestamp] [$Level] $Message"

    # Always write to log file (plain text, no colors)
    if ($NoNewLine) {
        Add-Content -Path $LogFile -Value $LogMessage -NoNewline
    } else {
        Add-Content -Path $LogFile -Value $LogMessage
    }

    # Console output - only show high-level messages (INFO, SUCCESS, WARNING, ERROR, STAGE)
    # DETAIL level only goes to log file
    if ($Level -ne 'DETAIL') {
        $ConsoleMessage = $Message

        # Use simple symbols instead of colored backgrounds to avoid terminal issues
        switch ($Level) {
            'STAGE'   { Write-Host "[*] $ConsoleMessage" }
            'SUCCESS' { Write-Host "[+] $ConsoleMessage" }
            'WARNING' { Write-Host "[!] $ConsoleMessage" }
            'ERROR'   { Write-Host "[x] $ConsoleMessage" }
            'INFO'    { Write-Host "    $ConsoleMessage" }
        }
    }
}

# Function to run commands and log detailed output
function Invoke-LoggedCommand {
    param(
        [string]$Command,
        [string]$Description,
        [switch]$CaptureOutput
    )

    Write-Log "Executing: $Description" -Level DETAIL
    Write-Log "Command: $Command" -Level DETAIL

    try {
        if ($CaptureOutput) {
            $Output = Invoke-Expression $Command 2>&1
            $Output | ForEach-Object { Write-Log $_.ToString() -Level DETAIL }
            return $Output
        } else {
            Invoke-Expression "$Command 2>&1" | ForEach-Object {
                Write-Log $_.ToString() -Level DETAIL
            }
        }
    } catch {
        Write-Log "Command failed: $_" -Level ERROR
        throw
    }
}

# ============================================================
# DEPLOYMENT START
# ============================================================

Write-Log "============================================================" -Level STAGE
Write-Log "AMBARI EMR DEPLOYMENT STARTED" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Log file: $LogFile" -Level INFO
Write-Log "" -Level INFO

Write-Log "Current AWS Identity:" -Level STAGE
$Identity = aws sts get-caller-identity 2>&1 | Out-String
Write-Log $Identity.Trim() -Level DETAIL
Write-Log "AWS Account: $((aws sts get-caller-identity --query Account --output text 2>&1).Trim())" -Level INFO

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 1: Pre-deployment Checks" -Level STAGE
Write-Log "============================================================" -Level STAGE

# Check that S3 bucket exists (should be created by setup script)
Write-Log "Checking for required S3 bucket..." -Level INFO
$BucketName = $Config.S3BucketName
$BucketExists = aws s3api head-bucket --bucket $BucketName --region $Config.Region 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Log "ERROR: S3 bucket '$BucketName' does not exist!" -Level ERROR
    Write-Log "Please run setup script first: .\bin\setup.ps1 -Environment $($Config.Environment)" -Level ERROR
    Write-Log "The setup script creates the S3 bucket required for deployment." -Level INFO
    throw "Missing S3 bucket - setup required"
}
Write-Log "S3 bucket verified: $BucketName" -Level SUCCESS

# Enhanced deployment state detection
$DeploymentTrackerExists = Test-Path (Join-Path $ProjectRoot "temp\deployed-resources.txt")
$TerraformStateExists = Test-Path (Join-Path $ProjectRoot "terraform\terraform.tfstate")
$TerraformPlanExists = Test-Path (Join-Path $ProjectRoot "terraform\ambari-emr.tfplan")

Write-Log "Checking for existing deployment..." -Level DETAIL
Write-Log "  Deployment tracker exists: $DeploymentTrackerExists" -Level DETAIL
Write-Log "  Terraform state exists: $TerraformStateExists" -Level DETAIL

if ($DeploymentTrackerExists -or $TerraformStateExists) {
    Write-Log "" -Level INFO
    Write-Log "EXISTING DEPLOYMENT DETECTED - Will update/resume deployment" -Level WARNING

    if ($DeploymentTrackerExists) {
        Write-Log "Found deployment tracker: temp\deployed-resources.txt" -Level INFO
        $TrackerContent = Get-Content (Join-Path $ProjectRoot "temp\deployed-resources.txt") -Raw
        Write-Log $TrackerContent -Level DETAIL
    }

    if ($TerraformStateExists) {
        Write-Log "Found Terraform state: terraform\terraform.tfstate" -Level INFO

        # Check what resources exist in state
        $TerraformDir = Join-Path $ProjectRoot "terraform"
        Push-Location $TerraformDir
        $StateList = terraform state list 2>$null
        Pop-Location

        if ($StateList) {
            Write-Log "Existing resources in Terraform state:" -Level DETAIL
            $StateList | ForEach-Object { Write-Log "  - $_" -Level DETAIL }
        }
    }

    Write-Log "Continuing with existing deployment (updating resources as needed)..." -Level SUCCESS
    Write-Log "Note: To start fresh, run .\ambari-purge-clean.ps1 first" -Level INFO
    $ContinueExisting = $true
} else {
    Write-Log "No existing deployment detected. Proceeding with fresh deployment." -Level SUCCESS
    $ContinueExisting = $false
}

Write-Log "Checking for required EC2 key pair..." -Level INFO
$KeyPairCheck = aws ec2 describe-key-pairs --key-names "ambari-emr-dev-key" --region ap-southeast-1 2>&1
Write-Log "Key pair check result: $LASTEXITCODE" -Level DETAIL

if ($LASTEXITCODE -ne 0) {
    Write-Log "" -Level INFO
    Write-Log "ERROR: EC2 key pair 'ambari-emr-dev-key' not found!" -Level ERROR
    Write-Log "The key pair is required for EMR cluster access." -Level ERROR
    Write-Log "Please run: .\ambari-emr-setup-configure.ps1 first" -Level INFO
    Read-Host "Press Enter to exit"
    exit 1
} else {
    Write-Log "EC2 key pair 'ambari-emr-dev-key' found" -Level SUCCESS
}

# Check and fix PEM key format if needed
Write-Log "Checking PEM key file format..." -Level INFO
$KeyFile = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem"

if (Test-Path $KeyFile) {
    $KeyContent = Get-Content $KeyFile -Raw
    Write-Log "PEM file size: $($KeyContent.Length) characters" -Level DETAIL
    
    # More comprehensive checks for invalid PEM format
    $LineCount = ($KeyContent -split "`n").Count
    $HasProperHeader = $KeyContent -match '-----BEGIN RSA PRIVATE KEY-----'
    $HasProperFooter = $KeyContent -match '-----END RSA PRIVATE KEY-----'
    $IsOnOneLine = $KeyContent -notmatch "`n" -or $LineCount -lt 5
    
    Write-Log "PEM validation - Lines: $LineCount, Header: $HasProperHeader, Footer: $HasProperFooter, OneLine: $IsOnOneLine" -Level DETAIL

    # Check if key needs formatting (all on one line or missing line breaks in key data)
    if ($IsOnOneLine -or ($LineCount -lt 10 -and $KeyContent.Length -gt 1000)) {
        Write-Log "PEM key has invalid format (insufficient line breaks). Fixing..." -Level WARNING

        # Remove any existing newlines/carriage returns to start clean
        $CleanKeyContent = $KeyContent -replace "`r`n", "" -replace "`n", "" -replace "`r", ""
        Write-Log "Cleaned key content length: $($CleanKeyContent.Length)" -Level DETAIL

        # Extract the key parts - support both RSA and other key types
        $KeyMatched = $false
        $FormattedKey = ""
        
        # Try RSA PRIVATE KEY format first
        if ($CleanKeyContent -match '-----BEGIN RSA PRIVATE KEY-----(.*?)-----END RSA PRIVATE KEY-----') {
            $KeyData = $Matches[1]
            $KeyMatched = $true
            Write-Log "Detected RSA PRIVATE KEY format" -Level DETAIL
            
            # Split the key data into 64-character lines
            $Lines = @()
            for ($i = 0; $i -lt $KeyData.Length; $i += 64) {
                $Length = [Math]::Min(64, $KeyData.Length - $i)
                $Lines += $KeyData.Substring($i, $Length)
            }
            
            # Reconstruct the PEM file with proper format and Unix line endings
            $FormattedKey = "-----BEGIN RSA PRIVATE KEY-----`n"
            $FormattedKey += ($Lines -join "`n")
            $FormattedKey += "`n-----END RSA PRIVATE KEY-----`n"
        }
        # Try PRIVATE KEY format (PKCS#8)
        elseif ($CleanKeyContent -match '-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----') {
            $KeyData = $Matches[1]
            $KeyMatched = $true
            Write-Log "Detected PKCS#8 PRIVATE KEY format" -Level DETAIL
            
            $Lines = @()
            for ($i = 0; $i -lt $KeyData.Length; $i += 64) {
                $Length = [Math]::Min(64, $KeyData.Length - $i)
                $Lines += $KeyData.Substring($i, $Length)
            }
            
            $FormattedKey = "-----BEGIN PRIVATE KEY-----`n"
            $FormattedKey += ($Lines -join "`n")
            $FormattedKey += "`n-----END PRIVATE KEY-----`n"
        }

        if ($KeyMatched) {
            # Backup original key
            $BackupKeyFile = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem.backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Copy-Item $KeyFile $BackupKeyFile -ErrorAction SilentlyContinue
            Write-Log "Original key backed up to: $BackupKeyFile" -Level DETAIL

            # Write fixed key using .NET method for better control
            try {
                [System.IO.File]::WriteAllText($KeyFile, $FormattedKey, [System.Text.UTF8Encoding]::new($false))
                Write-Log "PEM key format fixed successfully with proper line breaks" -Level SUCCESS

                # Set correct permissions (Windows equivalent of chmod 600)
                try {
                    $Acl = Get-Acl $KeyFile
                    $Acl.SetAccessRuleProtection($true, $false)
                    $Acl.Access | ForEach-Object { $Acl.RemoveAccessRule($_) | Out-Null }

                    $CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
                    $AccessRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                        $CurrentUser,
                        "Read",
                        "Allow"
                    )
                    $Acl.AddAccessRule($AccessRule)
                    Set-Acl -Path $KeyFile -AclObject $Acl

                    Write-Log "PEM key permissions set to read-only for current user" -Level DETAIL
                } catch {
                    Write-Log "Could not set restrictive permissions (not critical): $_" -Level DETAIL
                }

            } catch {
                Write-Log "Failed to write fixed PEM key: $_" -Level ERROR
                Write-Log "Trying alternative approach..." -Level WARNING

                # Alternative: Write to a new file with different name
                $FixedKeyFile = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem.fixed"
                try {
                    [System.IO.File]::WriteAllText($FixedKeyFile, $FormattedKey, [System.Text.UTF8Encoding]::new($false))
                    Write-Log "Fixed key saved to: $FixedKeyFile" -Level WARNING
                    Write-Log "You may need to manually replace $KeyFile with $FixedKeyFile" -Level WARNING
                } catch {
                    Write-Log "Could not save fixed key anywhere - permission denied" -Level ERROR
                    Write-Log "SSH access may not work. Consider running PowerShell as Administrator" -Level ERROR
                }
            }
        } else {
            Write-Log "Could not parse PEM key format - unrecognized key type" -Level WARNING
            Write-Log "SSH access may not work with current key format" -Level WARNING
        }
    } else {
        Write-Log "PEM key format appears valid (has $LineCount lines)" -Level SUCCESS
        
        # Additional validation - check line lengths in key data section
        $Lines = $KeyContent -split "`n"
        $KeyDataLines = $Lines | Where-Object { $_ -notmatch "-----BEGIN|-----END" -and $_.Trim() -ne "" }
        $InvalidLines = $KeyDataLines | Where-Object { $_.Length -gt 64 }
        
        if ($InvalidLines.Count -gt 0) {
            Write-Log "Warning: Found $($InvalidLines.Count) lines longer than 64 characters in key data" -Level WARNING
            Write-Log "This may cause SSH compatibility issues" -Level WARNING
        } else {
            Write-Log "PEM key format validation passed - all key data lines are properly formatted" -Level SUCCESS
        }
    }
} else {
    Write-Log "WARNING: PEM key file not found at: $KeyFile" -Level WARNING
    Write-Log "SSH access to bastion and EMR nodes will not work without the key file" -Level WARNING
    Write-Log "You may need to run: .\ambari-emr-setup-configure.ps1 first" -Level WARNING
}

Write-Log "Checking Terraform directory..." -Level DETAIL
$TerraformDir = Join-Path $ProjectRoot "terraform"
if (-not (Test-Path $TerraformDir)) {
    Write-Log "ERROR: Cannot find terraform directory at: $TerraformDir" -Level ERROR
    Read-Host "Press Enter to exit"
    exit 1
}

Set-Location $TerraformDir
Write-Log "Changed to terraform directory: $TerraformDir" -Level DETAIL

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 2: Initialize Terraform" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Initializing Terraform providers..." -Level INFO

# Clean up any locked provider files from previous failed runs
Write-Log "Cleaning up any locked provider files..." -Level DETAIL
if (Test-Path ".terraform") {
    Get-ChildItem ".terraform" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Remove-Item $_.FullName -Force -ErrorAction Stop
            Write-Log "Removed: $($_.FullName)" -Level DETAIL
        } catch {
            Write-Log "Provider file locked, moving .terraform directory..." -Level WARNING
            $BackupName = ".terraform_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
            Move-Item ".terraform" $BackupName -ErrorAction SilentlyContinue
            Write-Log "Moved .terraform to $BackupName" -Level DETAIL
            break
        }
    }
}

terraform init 2>&1 | ForEach-Object { Write-Log $_.ToString() -Level DETAIL }

if ($LASTEXITCODE -ne 0) {
    Write-Log "Terraform init failed, retrying with clean slate..." -Level WARNING

    # Force remove .terraform directory and retry
    if (Test-Path ".terraform") {
        $BackupName = ".terraform_backup_failed_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
        Write-Log "Moving locked .terraform directory to $BackupName" -Level DETAIL
        Move-Item ".terraform" $BackupName -Force -ErrorAction SilentlyContinue
    }

    Write-Log "Retrying terraform init..." -Level INFO
    terraform init 2>&1 | ForEach-Object { Write-Log $_.ToString() -Level DETAIL }

    if ($LASTEXITCODE -ne 0) {
        Write-Log "ERROR: Terraform init failed after retry" -Level ERROR
        Write-Log "This may be due to network issues or antivirus blocking provider installation" -Level ERROR
        Set-Location ".."
        Read-Host "Press Enter to exit"
        exit 1
    }
}

Write-Log "Terraform initialized successfully" -Level SUCCESS

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 2.5: Clean Up Conflicting Secrets" -Level STAGE
Write-Log "============================================================" -Level STAGE

# Check for and force-delete any secrets that would conflict with deployment
Write-Log "Checking for AWS Secrets Manager secrets that could conflict with deployment..." -Level INFO
$AwsCliPath = "C:\Program Files\Amazon\AWSCLIV2\aws.exe"
$Region = $Config.Region

try {
    Write-Log "Listing all secrets (including scheduled deletions) in region $Region..." -Level DETAIL
    $AllSecretsJson = & $AwsCliPath secretsmanager list-secrets --include-planned-deletion --region $Region --output json 2>&1 | Out-String
    $AwsExitCode = $LASTEXITCODE

    Write-Log "AWS CLI exit code: $AwsExitCode" -Level DETAIL
    Write-Log "AWS CLI raw output length: $($AllSecretsJson.Length) characters" -Level DETAIL

    if ($AwsExitCode -eq 0 -and $AllSecretsJson.Trim().StartsWith("{")) {
        try {
            $AllSecrets = $AllSecretsJson | ConvertFrom-Json

            if ($AllSecrets.SecretList) {
                $TotalSecrets = @($AllSecrets.SecretList).Count
                Write-Log "Found $TotalSecrets total secret(s) in Secrets Manager" -Level INFO

                # Filter for secrets matching our project patterns - wrap in @() to handle single items
                $ProjectSecrets = @($AllSecrets.SecretList | Where-Object {
                    $_.Name -match "iceberg|hive|data-migration|snowflake|emr|ambari"
                })

                Write-Log "Found $($ProjectSecrets.Count) project-related secret(s)" -Level DETAIL

                if ($ProjectSecrets.Count -gt 0) {
                    Write-Log "" -Level WARNING
                    Write-Log "FOUND $($ProjectSecrets.Count) PROJECT SECRET(S) - Checking if cleanup needed..." -Level WARNING

                    $SecretsToDelete = @()

                    foreach ($Secret in $ProjectSecrets) {
                        $SecretName = $Secret.Name

                        # Check if secret is scheduled for deletion OR already active
                        if ($Secret.DeletedDate) {
                            Write-Log "  ${SecretName}: SCHEDULED FOR DELETION (will conflict)" -Level WARNING
                            $SecretsToDelete += $Secret
                        } else {
                            Write-Log "  ${SecretName}: Active (may be from previous deployment)" -Level INFO
                            # Active secrets might be from a previous failed deployment, include them too
                            $SecretsToDelete += $Secret
                        }
                    }

                    if ($SecretsToDelete.Count -gt 0) {
                        Write-Log "" -Level WARNING
                        Write-Log "Cleaning up $($SecretsToDelete.Count) secret(s) to prevent conflicts..." -Level WARNING
                        Write-Log "" -Level WARNING

                        foreach ($Secret in $SecretsToDelete) {
                            $SecretName = $Secret.Name
                            $DeletedDate = $Secret.DeletedDate

                            Write-Host "" # Blank line for console readability
                            if ($DeletedDate) {
                                Write-Log "Processing: $SecretName (scheduled for deletion: $DeletedDate)" -Level WARNING
                            } else {
                                Write-Log "Processing: $SecretName (active - cleaning up for fresh deployment)" -Level WARNING
                            }

                            try {
                                if ($DeletedDate) {
                                    # If scheduled for deletion, restore first
                                    Write-Log "  [1/2] Restoring secret to enable force-delete..." -Level INFO
                                    $RestoreOutput = & $AwsCliPath secretsmanager restore-secret --secret-id $SecretName --region $Region 2>&1 | Out-String

                                    if ($LASTEXITCODE -eq 0) {
                                        Write-Log "  [1/2] Restored successfully" -Level SUCCESS
                                        Start-Sleep -Seconds 3
                                    } else {
                                        Write-Log "  [1/2] Failed to restore: $RestoreOutput" -Level ERROR
                                        Write-Log "  Attempting direct force-delete anyway..." -Level WARNING
                                    }
                                }

                                # Force delete (works for both active and restored secrets)
                                Write-Log "  [2/2] Force deleting permanently (no recovery window)..." -Level INFO
                                $DeleteOutput = & $AwsCliPath secretsmanager delete-secret --secret-id $SecretName --force-delete-without-recovery --region $Region 2>&1 | Out-String

                                if ($LASTEXITCODE -eq 0) {
                                    Write-Log "  [2/2] DELETED successfully - $SecretName is now gone" -Level SUCCESS
                                } else {
                                    Write-Log "  [2/2] FAILED to delete: $DeleteOutput" -Level ERROR
                                    throw "Failed to delete secret $SecretName - deployment may fail"
                                }
                            } catch {
                                Write-Log "  ERROR: $_" -Level ERROR
                                throw "Cannot clean up secret $SecretName - deployment cannot continue safely"
                            }
                        }

                        Write-Host "" # Blank line
                        Write-Log "Waiting 10 seconds for AWS to fully process secret deletions..." -Level INFO
                        Start-Sleep -Seconds 10

                        # Verify all secrets were deleted
                        Write-Log "Verifying secrets were deleted..." -Level INFO
                        $VerifyJson = & $AwsCliPath secretsmanager list-secrets --include-planned-deletion --region $Region --output json 2>&1 | Out-String
                        if ($LASTEXITCODE -eq 0) {
                            $VerifySecrets = $VerifyJson | ConvertFrom-Json
                            $RemainingSecrets = @($VerifySecrets.SecretList | Where-Object {
                                $_.Name -match "iceberg|hive|data-migration|snowflake|emr|ambari"
                            })

                            if ($RemainingSecrets.Count -gt 0) {
                                Write-Log "ERROR: $($RemainingSecrets.Count) secret(s) still exist!" -Level ERROR
                                foreach ($Sec in $RemainingSecrets) {
                                    $status = if ($Sec.DeletedDate) { "SCHEDULED FOR DELETION" } else { "ACTIVE" }
                                    Write-Log "  - $($Sec.Name): $status" -Level ERROR
                                }
                                throw "Secrets cleanup verification failed - deployment cannot continue"
                            } else {
                                Write-Log "Verification successful: All conflicting secrets have been removed" -Level SUCCESS
                            }
                        }

                        Write-Log "Secret cleanup completed successfully" -Level SUCCESS
                    }
                } else {
                    Write-Log "No project-related secrets found - safe to proceed" -Level SUCCESS
                }
            } else {
                Write-Log "No secrets found in AWS Secrets Manager" -Level INFO
            }
        } catch {
            Write-Log "ERROR parsing or processing secrets: $_" -Level ERROR
            Write-Log "Stack trace: $($_.ScriptStackTrace)" -Level DETAIL
            throw "Secrets Manager cleanup failed - cannot continue deployment"
        }
    } else {
        Write-Log "ERROR: AWS CLI failed or returned invalid JSON" -Level ERROR
        Write-Log "Exit code: $AwsExitCode" -Level ERROR
        Write-Log "Output: $AllSecretsJson" -Level ERROR
        throw "Cannot verify Secrets Manager state - deployment aborted for safety"
    }
} catch {
    Write-Log "FATAL ERROR in secrets cleanup: $_" -Level ERROR
    Write-Log "Stack trace: $($_.ScriptStackTrace)" -Level DETAIL
    Set-Location ".."
    Read-Host "Press Enter to exit"
    exit 1
}

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 3: Prepare Configuration" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Creating deployment configuration..." -Level INFO

# Create temporary deployment config
try {
    Copy-Item "environments\dev\terraform.tfvars" "temp_deployment.tfvars" -Force
    Write-Log "Copied terraform.tfvars to temp_deployment.tfvars" -Level DETAIL
} catch {
    Write-Log "ERROR: Cannot copy terraform.tfvars file: $_" -Level ERROR
    Set-Location ".."
    Read-Host "Press Enter to exit"
    exit 1
}

Write-Log "Using bucket name: ambari-im-emr-dev-ap-southeast-1" -Level INFO
Write-Log "Using predefined terraform.tfvars configuration" -Level SUCCESS

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 4: Validate Configuration" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Validating Terraform configuration..." -Level INFO

terraform validate 2>&1 | ForEach-Object { Write-Log $_.ToString() -Level DETAIL }

if ($LASTEXITCODE -ne 0) {
    Write-Log "ERROR: Terraform validation failed" -Level ERROR
    Remove-Item "temp_deployment.tfvars" -ErrorAction SilentlyContinue
    Set-Location ".."
    Read-Host "Press Enter to exit"
    exit 1
}

Write-Log "Configuration validated successfully" -Level SUCCESS

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 5: Plan Deployment" -Level STAGE
Write-Log "============================================================" -Level STAGE

if ($ContinueExisting) {
    Write-Log "Creating update plan for existing deployment..." -Level INFO
} else {
    Write-Log "Creating deployment plan for fresh installation..." -Level INFO
}

terraform plan -var-file="temp_deployment.tfvars" -out="ambari-emr.tfplan" 2>&1 | ForEach-Object {
    Write-Log $_.ToString() -Level DETAIL
}

if ($LASTEXITCODE -ne 0) {
    Write-Log "Plan failed, checking for resource conflicts..." -Level WARNING

    # Get the full plan output to check for conflicts
    $PlanOutput = terraform plan -var-file="temp_deployment.tfvars" 2>&1 | Out-String
    Write-Log $PlanOutput -Level DETAIL

    $ImportAttempted = $false

    # Handle IAM Role conflicts
    if ($PlanOutput -match "EntityAlreadyExists.*Role with name ([^\s]+) already exists") {
        $RoleName = $Matches[1]
        Write-Log "IAM Role conflict detected: $RoleName" -Level WARNING
        Write-Log "Attempting to import existing IAM role..." -Level INFO

        # Determine the terraform resource address based on role name
        $ResourceAddress = ""
        if ($RoleName -match "emr-service-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_service_role"
        } elseif ($RoleName -match "emr-instance-profile-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_instance_profile_role"
        } elseif ($RoleName -match "emr-autoscaling-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_autoscaling_role"
        }

        if ($ResourceAddress) {
            Write-Log "Importing role: $RoleName to $ResourceAddress" -Level INFO
            terraform import -var-file="temp_deployment.tfvars" "$ResourceAddress" "$RoleName" 2>&1 | ForEach-Object {
                Write-Log $_.ToString() -Level DETAIL
            }

            if ($LASTEXITCODE -eq 0) {
                Write-Log "IAM Role imported successfully" -Level SUCCESS
                $ImportAttempted = $true
            } else {
                Write-Log "Failed to import IAM role" -Level WARNING
            }
        }
    }

    # S3 bucket should now exist from setup.ps1 - no import needed

    # Handle IAM Instance Profile conflicts
    if ($PlanOutput -match "EntityAlreadyExists.*Instance Profile.*already exists") {
        Write-Log "IAM Instance Profile conflict detected" -Level WARNING

        # Extract profile name if possible
        if ($PlanOutput -match "iceberg-data-migration-dev-emr-instance-profile") {
            $ProfileName = "iceberg-data-migration-dev-emr-instance-profile"
            Write-Log "Importing instance profile: $ProfileName" -Level INFO

            terraform import -var-file="temp_deployment.tfvars" "module.iam.aws_iam_instance_profile.emr_instance_profile" "$ProfileName" 2>&1 | ForEach-Object {
                Write-Log $_.ToString() -Level DETAIL
            }

            if ($LASTEXITCODE -eq 0) {
                Write-Log "Instance Profile imported successfully" -Level SUCCESS
                $ImportAttempted = $true
            }
        }
    }

    # If we imported resources, retry the plan
    if ($ImportAttempted) {
        Write-Log "Retrying plan after importing existing resources..." -Level INFO

        terraform plan -var-file="temp_deployment.tfvars" -out="ambari-emr.tfplan" 2>&1 | ForEach-Object {
            Write-Log $_.ToString() -Level DETAIL
        }

        if ($LASTEXITCODE -eq 0) {
            Write-Log "Plan succeeded after importing resources" -Level SUCCESS
        }
    }

    # If still failing, show error
    if ($LASTEXITCODE -ne 0) {
        Write-Log "ERROR: Terraform plan failed even after import attempts" -Level ERROR
        Write-Log "Some resources may need manual cleanup" -Level ERROR
        Write-Log "Run: .\ambari-purge-clean.ps1 for complete cleanup" -Level INFO
        Remove-Item "temp_deployment.tfvars" -ErrorAction SilentlyContinue
        Set-Location ".."
        Read-Host "Press Enter to exit"
        exit 1
    }
}

# Show plan summary
$PlanOutput = terraform show "ambari-emr.tfplan" 2>$null | Out-String
Write-Log $PlanOutput -Level DETAIL

# Count changes (simplified for display)
$AddCount = ([regex]::Matches($PlanOutput, "\+\s")).Count
$ChangeCount = ([regex]::Matches($PlanOutput, "~\s")).Count
$DeleteCount = ([regex]::Matches($PlanOutput, "-\s")).Count

Write-Log "Plan Summary:" -Level INFO
Write-Log "  Resources to add: $AddCount" -Level INFO
Write-Log "  Resources to change: $ChangeCount" -Level INFO
Write-Log "  Resources to delete: $DeleteCount" -Level INFO

if ($AddCount -eq 0 -and $ChangeCount -eq 0 -and $DeleteCount -eq 0) {
    Write-Log "No changes detected - infrastructure is already up to date!" -Level SUCCESS
}

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "DEPLOYMENT PLAN READY" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "" -Level INFO
Write-Log "Deployment will create/update:" -Level INFO
Write-Log "  - S3 Bucket in ap-southeast-1 region" -Level INFO
Write-Log "  - VPC with Multi-AZ setup" -Level INFO
Write-Log "  - EMR Cluster (Spark 3.5, Trino, Hadoop)" -Level INFO
Write-Log "  - Bastion Host with Elastic IP (for external access)" -Level INFO
Write-Log "  - External Hive Metastore on ECS Fargate (if enabled)" -Level INFO
Write-Log "  - PostgreSQL RDS Database (if Hive enabled)" -Level INFO
Write-Log "  - All required IAM roles and security groups" -Level INFO
Write-Log "" -Level INFO
Write-Log "Proceeding with automatic deployment (no confirmation needed)..." -Level SUCCESS

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 6: Execute Deployment" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Starting deployment (this will take 10-20 minutes)..." -Level INFO
Write-Log "" -Level INFO

# Capture deployment start time
$DeploymentStartTime = Get-Date
$DeploymentFilePath = Join-Path $ProjectRoot "temp\deployed-resources.txt"

if ($ContinueExisting) {
    Write-Log "Updating existing deployment tracking..." -Level DETAIL

    $UpdateInfo = @"

===== DEPLOYMENT UPDATE =====
Update started: $DeploymentStartTime
Type: Infrastructure update/continuation
Region: ap-southeast-1
"@

    if (Test-Path $DeploymentFilePath) {
        Add-Content -Path $DeploymentFilePath -Value $UpdateInfo
    } else {
        $DeploymentInfo = @"
Deployment recovered: $DeploymentStartTime
Region: ap-southeast-1
Type: Continued from existing Terraform state

===== DEPLOYED RESOURCES =====
"@
        Set-Content -Path $DeploymentFilePath -Value $DeploymentInfo
    }
} else {
    Write-Log "Creating fresh deployment tracking..." -Level DETAIL

    $DeploymentInfo = @"
Deployment started: $DeploymentStartTime
Region: ap-southeast-1
Type: Fresh deployment

===== DEPLOYED RESOURCES =====
"@
    Set-Content -Path $DeploymentFilePath -Value $DeploymentInfo
}

# Progress tracking variables
$script:ResourcesCreated = 0
$script:ResourcesModified = 0
$script:ResourcesDestroyed = 0
$script:CurrentResource = ""
$script:CurrentResourceStartTime = Get-Date
$script:LastProgressUpdate = Get-Date
$script:LastHeartbeat = Get-Date

# Function to get friendly resource name and expected duration
function Get-ResourceInfo {
    param([string]$ResourceName)

    $FriendlyName = $ResourceName
    $ExpectedMinutes = 1
    $Description = ""

    # NAT Gateway
    if ($ResourceName -match "nat_gateway") {
        $FriendlyName = "NAT Gateway"
        $ExpectedMinutes = 12
        $Description = "NAT Gateway creation typically takes 10-15 minutes - AWS is allocating Elastic IP and configuring network routing"
    }
    # RDS Database
    elseif ($ResourceName -match "aws_db_instance" -or $ResourceName -match "rds") {
        $FriendlyName = "RDS Database Instance"
        $ExpectedMinutes = 8
        $Description = "RDS instance creation typically takes 5-10 minutes - AWS is provisioning database, configuring backups, and setting up multi-AZ if enabled"
    }
    # EMR Cluster
    elseif ($ResourceName -match "aws_emr_cluster") {
        $FriendlyName = "EMR Cluster"
        $ExpectedMinutes = 15
        $Description = "EMR cluster creation typically takes 10-20 minutes - AWS is launching EC2 instances, installing Hadoop/Spark/Trino, and configuring the cluster"
    }
    # ECS Service
    elseif ($ResourceName -match "aws_ecs_service") {
        $FriendlyName = "ECS Service (Hive Metastore)"
        $ExpectedMinutes = 5
        $Description = "ECS service deployment typically takes 3-7 minutes - AWS is pulling Docker images and starting containers"
    }
    # Internet Gateway
    elseif ($ResourceName -match "internet_gateway") {
        $FriendlyName = "Internet Gateway"
        $ExpectedMinutes = 2
        $Description = "Internet Gateway creation typically takes 1-3 minutes"
    }
    # VPC
    elseif ($ResourceName -match "aws_vpc") {
        $FriendlyName = "VPC Network"
        $ExpectedMinutes = 1
        $Description = "VPC creation is usually quick (under 1 minute)"
    }
    # Subnets
    elseif ($ResourceName -match "aws_subnet") {
        $FriendlyName = "VPC Subnet"
        $ExpectedMinutes = 1
        $Description = "Subnet creation is usually quick (under 1 minute)"
    }
    # Security Groups
    elseif ($ResourceName -match "security_group") {
        $FriendlyName = "Security Group"
        $ExpectedMinutes = 1
        $Description = "Security group creation is usually quick (under 1 minute)"
    }
    # Route Tables
    elseif ($ResourceName -match "route_table") {
        $FriendlyName = "Route Table"
        $ExpectedMinutes = 1
        $Description = "Route table creation is usually quick (under 1 minute)"
    }
    # EC2 Instance (Bastion)
    elseif ($ResourceName -match "aws_instance") {
        $FriendlyName = "EC2 Instance (Bastion Host)"
        $ExpectedMinutes = 3
        $Description = "EC2 instance creation typically takes 2-4 minutes - AWS is launching the instance and running initialization scripts"
    }
    # IAM Roles
    elseif ($ResourceName -match "aws_iam") {
        $FriendlyName = "IAM Role/Policy"
        $ExpectedMinutes = 1
        $Description = "IAM resource creation is usually quick (under 1 minute)"
    }
    # EBS Volume
    elseif ($ResourceName -match "ebs_volume") {
        $FriendlyName = "EBS Volume"
        $ExpectedMinutes = 2
        $Description = "EBS volume creation typically takes 1-3 minutes"
    }
    # Elastic IP
    elseif ($ResourceName -match "eip") {
        $FriendlyName = "Elastic IP Address"
        $ExpectedMinutes = 1
        $Description = "Elastic IP allocation is usually quick (under 1 minute)"
    }
    # Default: Shorten the Terraform resource path
    else {
        $FriendlyName = $ResourceName -replace "^module\.", "" -replace "^aws_", ""
        if ($FriendlyName.Length -gt 50) {
            $FriendlyName = $FriendlyName.Substring(0, 47) + "..."
        }
    }

    return @{
        FriendlyName = $FriendlyName
        ExpectedMinutes = $ExpectedMinutes
        Description = $Description
    }
}

# Function to show progress indicator with heartbeat
function Show-Progress {
    param(
        [string]$ResourceName,
        [string]$Action,
        [switch]$Heartbeat
    )

    $Elapsed = ((Get-Date) - $DeploymentStartTime).TotalMinutes
    $ElapsedStr = "{0:N1}" -f $Elapsed
    $TotalResources = $script:ResourcesCreated + $script:ResourcesModified + $script:ResourcesDestroyed

    $ResourceInfo = Get-ResourceInfo -ResourceName $ResourceName
    $FriendlyName = $ResourceInfo.FriendlyName

    if ($Heartbeat) {
        # Heartbeat update - show we're still working
        $ResourceElapsed = ((Get-Date) - $script:CurrentResourceStartTime).TotalMinutes
        $ResourceElapsedStr = "{0:N1}" -f $ResourceElapsed

        $ExpectedStr = "~$($ResourceInfo.ExpectedMinutes)m"
        Write-Host "`r    $Action $FriendlyName | Resource: ${ResourceElapsedStr}m / ${ExpectedStr} | Total Elapsed: ${ElapsedStr}m | Resources: $TotalResources" -NoNewline
    } else {
        # Normal progress update
        Write-Host "`r    $Action $FriendlyName | Elapsed: ${ElapsedStr}m | Total: $TotalResources" -NoNewline
    }
}

# Apply deployment with progress tracking and error recovery
Write-Log "Applying Terraform changes..." -Level INFO
Write-Host ""

$ApplyOutput = ""
$ApplyErrors = @()

terraform apply "ambari-emr.tfplan" 2>&1 | ForEach-Object {
    $Line = $_.ToString()
    $ApplyOutput += $Line + "`n"

    # Always log to file
    Write-Log $Line -Level DETAIL

    # Track resource creation/modification/destruction
    if ($Line -match "^([^:]+):\s*(Creating|Modifying|Destroying)") {
        $ResourceName = $Matches[1].Trim()
        $Action = $Matches[2]
        $script:CurrentResource = $ResourceName
        $script:CurrentResourceStartTime = Get-Date
        $script:LastHeartbeat = Get-Date

        # Get resource info to show description for slow resources
        $ResourceInfo = Get-ResourceInfo -ResourceName $ResourceName

        Show-Progress -ResourceName $ResourceName -Action $Action

        # Show helpful message for known slow resources
        if ($ResourceInfo.Description -and $ResourceInfo.ExpectedMinutes -gt 3) {
            Write-Host ""
            Write-Log "NOTE: $($ResourceInfo.Description)" -Level INFO
            Write-Host ""
        }
    }

    # Track completion with specific resource name
    if ($Line -match "^([^:]+):\s*(Creation|Modification|Destruction)\s+complete") {
        $ResourceName = $Matches[1].Trim()
        $CompletionType = $Matches[2]

        switch ($CompletionType) {
            "Creation"     { $script:ResourcesCreated++; $Action = "Created" }
            "Modification" { $script:ResourcesModified++; $Action = "Modified" }
            "Destruction"  { $script:ResourcesDestroyed++; $Action = "Destroyed" }
        }

        Show-Progress -ResourceName $ResourceName -Action $Action
        Write-Host ""  # New line after completion
    }

    # Heartbeat - update every 60 seconds to show we're still working
    $TimeSinceLastHeartbeat = ((Get-Date) - $script:LastHeartbeat).TotalSeconds
    if ($TimeSinceLastHeartbeat -ge 60 -and $script:CurrentResource) {
        $script:LastHeartbeat = Get-Date
        Show-Progress -ResourceName $script:CurrentResource -Action "Still working on" -Heartbeat
    }

    # Collect errors for analysis
    if ($Line -match "Error:|Failed:" -and $Line -notmatch "^\s*$") {
        Write-Host ""
        Write-Log $Line -Level ERROR
        $ApplyErrors += $Line
    }
}

Write-Host ""  # Clear progress line
Write-Log "" -Level INFO

if ($LASTEXITCODE -ne 0) {
    Write-Log "Deployment encountered errors - checking if recoverable..." -Level WARNING

    $RecoveryAttempted = $false

    # S3 bucket should now exist from setup.ps1 - no recovery needed

    # Check for IAM role conflicts
    if ($ApplyOutput -match "EntityAlreadyExists.*Role with name ([^\s]+) already exists") {
        $RoleName = $Matches[1]
        Write-Log "IAM Role conflict detected during apply: $RoleName" -Level WARNING

        # Determine resource address
        $ResourceAddress = ""
        if ($RoleName -match "emr-service-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_service_role"
        } elseif ($RoleName -match "emr-instance-profile-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_instance_profile_role"
        } elseif ($RoleName -match "emr-autoscaling-role") {
            $ResourceAddress = "module.iam.aws_iam_role.emr_autoscaling_role"
        }

        if ($ResourceAddress) {
            Write-Log "Importing existing IAM role: $RoleName" -Level INFO
            terraform import -var-file="temp_deployment.tfvars" "$ResourceAddress" "$RoleName" 2>&1 | ForEach-Object {
                Write-Log $_.ToString() -Level DETAIL
            }

            if ($LASTEXITCODE -eq 0) {
                Write-Log "IAM role imported successfully" -Level SUCCESS
                $RecoveryAttempted = $true
            }
        }
    }

    # If we recovered from errors, retry the apply
    if ($RecoveryAttempted) {
        Write-Log "Retrying deployment after importing conflicting resources..." -Level INFO
        Write-Host ""

        # Re-plan with imported resources
        terraform plan -var-file="temp_deployment.tfvars" -out="ambari-emr.tfplan" 2>&1 | ForEach-Object {
            Write-Log $_.ToString() -Level DETAIL
        }

        if ($LASTEXITCODE -eq 0) {
            Write-Log "Plan succeeded after import, reapplying..." -Level SUCCESS

            # Retry apply
            terraform apply "ambari-emr.tfplan" 2>&1 | ForEach-Object {
                $Line = $_.ToString()
                Write-Log $Line -Level DETAIL

                # Track progress
                if ($Line -match "^([^:]+):\s*(Creating|Modifying|Destroying)") {
                    $ResourceName = $Matches[1].Trim()
                    $Action = $Matches[2]
                    $script:CurrentResource = $ResourceName
                    $script:CurrentResourceStartTime = Get-Date
                    $script:LastHeartbeat = Get-Date

                    $ResourceInfo = Get-ResourceInfo -ResourceName $ResourceName
                    Show-Progress -ResourceName $ResourceName -Action $Action

                    if ($ResourceInfo.Description -and $ResourceInfo.ExpectedMinutes -gt 3) {
                        Write-Host ""
                        Write-Log "NOTE: $($ResourceInfo.Description)" -Level INFO
                        Write-Host ""
                    }
                }

                if ($Line -match "^([^:]+):\s*(Creation|Modification|Destruction)\s+complete") {
                    $ResourceName = $Matches[1].Trim()
                    $CompletionType = $Matches[2]
                    switch ($CompletionType) {
                        "Creation"     { $script:ResourcesCreated++; $Action = "Created" }
                        "Modification" { $script:ResourcesModified++; $Action = "Modified" }
                        "Destruction"  { $script:ResourcesDestroyed++; $Action = "Destroyed" }
                    }
                    Show-Progress -ResourceName $ResourceName -Action $Action
                    Write-Host ""
                }

                # Heartbeat for retry too
                $TimeSinceLastHeartbeat = ((Get-Date) - $script:LastHeartbeat).TotalSeconds
                if ($TimeSinceLastHeartbeat -ge 60 -and $script:CurrentResource) {
                    $script:LastHeartbeat = Get-Date
                    Show-Progress -ResourceName $script:CurrentResource -Action "Still working on" -Heartbeat
                }

                if ($Line -match "Error:|Failed:") {
                    Write-Host ""
                    Write-Log $Line -Level ERROR
                }
            }

            Write-Host ""
        }
    }

    # Final check
    if ($LASTEXITCODE -ne 0) {
        Write-Log "Deployment failed even after recovery attempts" -Level ERROR
        Write-Log "Check the log file for details: $LogFile" -Level ERROR
        Write-Log "" -Level INFO
        Write-Log "Common solutions:" -Level INFO
        Write-Log "  1. Run .\ambari-purge-clean.ps1 for complete cleanup" -Level INFO
        Write-Log "  2. Check AWS Console for conflicting resources" -Level INFO
        Write-Log "  3. Review detailed logs in: $LogFile" -Level INFO
        Write-Log "" -Level INFO
        Remove-Item "temp_deployment.tfvars" -ErrorAction SilentlyContinue
        Set-Location ".."
        Read-Host "Press Enter to exit"
        exit 1
    }
}

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 7: Check for Bastion Updates" -Level STAGE
Write-Log "============================================================" -Level STAGE

# Check if bastion exists and if it needs to be recreated due to user_data changes
$BastionExists = terraform state list 2>$null | Select-String "module.bastion"

if ($BastionExists) {
    Write-Log "Bastion instance found in state" -Level INFO

    # Check if terraform detected bastion needs replacement
    Write-Log "Checking if bastion configuration changed..." -Level INFO
    $BastionPlan = terraform plan -var-file="temp_deployment.tfvars" -detailed-exitcode 2>&1 | Out-String

    # Check if bastion must be replaced (user_data changed)
    if ($BastionPlan -match 'module\.bastion\[0\]\.aws_instance\.bastion.*must be replaced' -or
        $BastionPlan -match 'module\.bastion\[0\]\.aws_instance\.bastion.*will be replaced') {

        Write-Log "Bastion user-data has changed - forcing recreation to apply nginx fixes" -Level WARNING
        Write-Log "Tainting bastion instance..." -Level INFO

        terraform taint 'module.bastion[0].aws_instance.bastion' 2>&1 | ForEach-Object {
            Write-Log $_.ToString() -Level DETAIL
        }

        Write-Log "Applying bastion recreation with updated configuration..." -Level INFO
        $ApplyOutput = terraform apply -var-file="temp_deployment.tfvars" -auto-approve 2>&1

        $ApplyOutput | ForEach-Object {
            $Line = $_.ToString()
            Write-Log $Line -Level DETAIL

            if ($Line -match "Apply complete!" -or $Line -match "Resources:.*created.*modified.*destroyed") {
                Write-Log $Line -Level SUCCESS
            } elseif ($Line -match "Error:|Failed:" -and $Line -notmatch "^\s*$") {
                Write-Log $Line -Level ERROR
            }
        }

        if ($LASTEXITCODE -eq 0) {
            Write-Log "Bastion successfully recreated with updated nginx configuration" -Level SUCCESS
        } else {
            Write-Log "Bastion recreation had issues, continuing with verification..." -Level WARNING
        }
    } else {
        Write-Log "Bastion configuration is up to date (no user-data changes)" -Level SUCCESS
    }

    Write-Log "Waiting 90 seconds for bastion services to initialize..." -Level INFO
    Start-Sleep -Seconds 90

} else {
    Write-Log "Bastion not enabled in this deployment" -Level INFO
}

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 8: Verify Services Are Running" -Level STAGE
Write-Log "============================================================" -Level STAGE

# Get outputs early for verification
$EmrClusterId = terraform output -raw emr_cluster_id 2>$null
$EmrMasterDns = terraform output -raw emr_master_public_dns 2>$null
$EmrMasterPrivateDns = terraform output -raw emr_master_private_dns 2>$null
$BastionPublicIp = terraform output -raw bastion_public_ip 2>$null
$KeyFile = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem"

Write-Log "Verifying deployed services are running..." -Level INFO
$VerificationErrors = @()

# Verify bastion nginx if enabled
if ($BastionPublicIp -and (Test-Path $KeyFile)) {
    Write-Log "Verifying bastion nginx service..." -Level INFO

    try {
        # First check if user-data completed successfully
        Write-Log "Checking bastion user-data completion..." -Level INFO
        $UserDataCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "test -f /var/log/bastion-setup-complete && echo 'complete' || echo 'incomplete'" 2>$null

        if ($UserDataCheck -eq "complete") {
            Write-Log "SUCCESS: Bastion user-data script completed" -Level SUCCESS
        } else {
            Write-Log "WARNING: Bastion user-data may not have completed yet" -Level WARNING

            # Check for failure marker
            $FailureCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "test -f /var/log/bastion-setup-failed && cat /var/log/bastion-setup-failed" 2>$null

            if ($FailureCheck) {
                Write-Log "ERROR: Bastion setup failed: $FailureCheck" -Level ERROR
                Write-Log "Fetching user-data logs..." -Level WARNING
                $UserDataLogs = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo tail -100 /var/log/user-data.log" 2>&1
                Write-Log $UserDataLogs -Level DETAIL
                $VerificationErrors += "Bastion user-data script failed"
            }
        }

        # Check if nginx is running on bastion
        Write-Log "Checking nginx service status..." -Level INFO
        $NginxCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "systemctl is-active nginx" 2>$null

        if ($NginxCheck -eq "active") {
            Write-Log "SUCCESS: Nginx is running on bastion" -Level SUCCESS

            # Check if nginx is listening on port 8443
            $PortCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo netstat -tuln | grep ':8443'" 2>$null

            if ($PortCheck) {
                Write-Log "SUCCESS: Nginx is listening on port 8443" -Level SUCCESS
            } else {
                Write-Log "WARNING: Nginx may not be listening on port 8443" -Level WARNING
                Write-Log "Checking all listening ports..." -Level INFO
                $AllPorts = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo netstat -tuln | grep LISTEN" 2>$null
                Write-Log $AllPorts -Level DETAIL
                $VerificationErrors += "Bastion nginx not listening on port 8443"
            }
        } else {
            Write-Log "ERROR: Nginx is not running on bastion" -Level ERROR

            # Check if nginx is even installed
            $NginxInstalled = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "command -v nginx && echo 'installed' || echo 'not installed'" 2>$null

            if ($NginxInstalled -match "not installed") {
                Write-Log "ERROR: Nginx is not installed on bastion!" -Level ERROR
                Write-Log "Fetching user-data installation logs..." -Level WARNING
                $InstallLogs = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo grep -A 20 'Installing nginx' /var/log/user-data.log" 2>&1
                Write-Log $InstallLogs -Level DETAIL
                $VerificationErrors += "Nginx not installed on bastion"
            } else {
                Write-Log "Nginx is installed, attempting to start..." -Level WARNING

                $StartResult = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo systemctl start nginx && sudo systemctl enable nginx" 2>&1
                Start-Sleep -Seconds 5

                $NginxCheckRetry = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "systemctl is-active nginx" 2>$null

                if ($NginxCheckRetry -eq "active") {
                    Write-Log "SUCCESS: Nginx started successfully" -Level SUCCESS
                } else {
                    Write-Log "ERROR: Failed to start nginx on bastion" -Level ERROR
                    Write-Log "Fetching nginx logs..." -Level WARNING
                    $NginxLogs = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "sudo journalctl -u nginx -n 30 --no-pager" 2>&1
                    Write-Log $NginxLogs -Level DETAIL
                    $VerificationErrors += "Bastion nginx failed to start"
                }
            }
        }
    } catch {
        Write-Log "WARNING: Could not verify bastion nginx: $_" -Level WARNING
        $VerificationErrors += "Could not SSH to bastion to verify nginx"
    }
} else {
    Write-Log "Skipping bastion verification (not enabled or no SSH key)" -Level INFO
}

# Verify EMR Trino if cluster is running
if ($EmrClusterId) {
    Write-Log "Verifying EMR cluster and Trino service..." -Level INFO

    # Check EMR cluster state
    $ClusterState = & "C:\Program Files\Amazon\AWSCLIV2\aws.exe" emr describe-cluster --cluster-id $EmrClusterId --region $($Config.Region) --query "Cluster.Status.State" --output text 2>$null

    Write-Log "EMR Cluster State: $ClusterState" -Level INFO

    if ($ClusterState -eq "WAITING" -or $ClusterState -eq "RUNNING") {
        Write-Log "SUCCESS: EMR cluster is running" -Level SUCCESS

        # Try to verify Trino via bastion if available
        if ($BastionPublicIp -and $EmrMasterPrivateDns -and (Test-Path $KeyFile)) {
            Write-Log "Checking Trino service on EMR master via bastion..." -Level INFO

            # Wait a bit for Trino to be fully initialized (already waited 90s in Step 7)
            Write-Log "Waiting 60 additional seconds for Trino initialization..." -Level INFO
            Start-Sleep -Seconds 60

            try {
                # Check if we can SSH to bastion first
                Write-Log "Testing SSH connectivity to bastion..." -Level INFO
                $BastionTest = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 ec2-user@$BastionPublicIp "echo 'connected'" 2>$null

                if ($BastionTest -eq "connected") {
                    Write-Log "SUCCESS: Can connect to bastion via SSH" -Level SUCCESS

                    # Now try to reach EMR master through bastion
                    Write-Log "Testing SSH connectivity to EMR master via bastion..." -Level INFO
                    $EmrTest = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ProxyCommand="ssh -i $KeyFile -o StrictHostKeyChecking=no -W %h:%p ec2-user@$BastionPublicIp" hadoop@$EmrMasterPrivateDns "echo 'connected'" 2>$null

                    if ($EmrTest -eq "connected") {
                        Write-Log "SUCCESS: Can connect to EMR master via bastion" -Level SUCCESS

                        # Check Trino process
                        $TrinoCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ProxyCommand="ssh -i $KeyFile -o StrictHostKeyChecking=no -W %h:%p ec2-user@$BastionPublicIp" hadoop@$EmrMasterPrivateDns "ps aux | grep -i trino | grep -v grep" 2>$null

                        if ($TrinoCheck) {
                            Write-Log "SUCCESS: Trino process found on EMR master" -Level SUCCESS

                            # Check if Trino is listening on port 8080
                            $TrinoPortCheck = ssh -i $KeyFile -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ProxyCommand="ssh -i $KeyFile -o StrictHostKeyChecking=no -W %h:%p ec2-user@$BastionPublicIp" hadoop@$EmrMasterPrivateDns "sudo netstat -tuln | grep ':8080'" 2>$null

                            if ($TrinoPortCheck) {
                                Write-Log "SUCCESS: Trino is listening on port 8080" -Level SUCCESS
                            } else {
                                Write-Log "WARNING: Trino may not be listening on port 8080 yet" -Level WARNING
                                Write-Log "Trino may still be starting up (can take 5-10 minutes)" -Level INFO
                            }
                        } else {
                            Write-Log "WARNING: Trino process not found on EMR master" -Level WARNING
                            Write-Log "Trino may still be initializing (can take 5-10 minutes)" -Level INFO
                        }
                    } else {
                        Write-Log "WARNING: Cannot SSH to EMR master via bastion" -Level WARNING
                        Write-Log "This may be due to security group rules or key issues" -Level INFO
                        $VerificationErrors += "Cannot SSH to EMR master via bastion"
                    }
                } else {
                    Write-Log "WARNING: Cannot SSH to bastion" -Level WARNING
                    $VerificationErrors += "Cannot SSH to bastion host"
                }
            } catch {
                Write-Log "WARNING: Could not verify Trino via SSH: $_" -Level WARNING
                Write-Log "This may be expected if services are still initializing" -Level INFO
            }
        } else {
            Write-Log "Skipping Trino SSH verification (bastion not available or no SSH key)" -Level INFO
        }
    } else {
        Write-Log "ERROR: EMR cluster is not in RUNNING/WAITING state: $ClusterState" -Level ERROR
        $VerificationErrors += "EMR cluster not running: $ClusterState"
    }
} else {
    Write-Log "No EMR cluster ID found - skipping EMR verification" -Level INFO
}

# Report verification results
Write-Log "" -Level INFO
if ($VerificationErrors.Count -eq 0) {
    Write-Log "All service verifications passed!" -Level SUCCESS
} else {
    Write-Log "Service verification completed with warnings:" -Level WARNING
    foreach ($Error in $VerificationErrors) {
        Write-Log "  - $Error" -Level WARNING
    }
    Write-Log "" -Level WARNING
    Write-Log "IMPORTANT: Some services may not be fully started yet" -Level WARNING
    Write-Log "Please allow 5-10 minutes for all services to initialize" -Level WARNING
    Write-Log "You can check service status by SSHing to the bastion host" -Level INFO
}

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "STEP 9: Capture Deployment Information" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "Collecting deployed resource information..." -Level INFO

# Get terraform outputs
terraform output -json 2>&1 | Set-Content "terraform-outputs.json"
Write-Log "Terraform outputs saved to terraform-outputs.json" -Level DETAIL

# Extract key resource information
$EmrClusterId = terraform output -raw emr_cluster_id 2>$null
$EmrMasterDns = terraform output -raw emr_master_public_dns 2>$null
$TrinoUrl = terraform output -raw trino_ui_url 2>$null
$BastionPublicIp = terraform output -raw bastion_public_ip 2>$null
$BastionSshCommand = terraform output -raw bastion_ssh_command 2>$null
$TrinoPublicUrl = terraform output -raw trino_ui_public_url 2>$null

Write-Log "EMR Cluster ID: $EmrClusterId" -Level DETAIL
Write-Log "EMR Master DNS: $EmrMasterDns" -Level DETAIL
Write-Log "Trino URL: $TrinoUrl" -Level DETAIL
Write-Log "Bastion Public IP: $BastionPublicIp" -Level DETAIL
Write-Log "Bastion SSH: $BastionSshCommand" -Level DETAIL
Write-Log "Trino Public URL: $TrinoPublicUrl" -Level DETAIL

$ResourceInfo = @"

EMR Cluster ID: $EmrClusterId
EMR Master DNS: $EmrMasterDns
Trino UI URL (internal): $TrinoUrl

BASTION HOST (Public Access):
Bastion Public IP: $BastionPublicIp
Trino UI Public URL: $TrinoPublicUrl
SSH to Bastion: $BastionSshCommand

Terraform state file: terraform\terraform.tfstate
Terraform outputs: terraform\terraform-outputs.json
Deployment log: $LogFile

Deployment completed: $(Get-Date)
Total deployment time: $("{0:N1}" -f ((Get-Date) - $DeploymentStartTime).TotalMinutes) minutes
"@

Add-Content -Path $DeploymentFilePath -Value $ResourceInfo

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "DEPLOYMENT SUCCESSFUL!" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "" -Level SUCCESS

$TotalTime = ((Get-Date) - $DeploymentStartTime).TotalMinutes
$TotalResources = $script:ResourcesCreated + $script:ResourcesModified + $script:ResourcesDestroyed
Write-Log "Resources: Created=$script:ResourcesCreated, Modified=$script:ResourcesModified, Destroyed=$script:ResourcesDestroyed (Total=$TotalResources)" -Level SUCCESS
Write-Log "Total Deployment Time: $("{0:N1}" -f $TotalTime) minutes" -Level SUCCESS
Write-Log "" -Level INFO

Write-Log "Cluster Information:" -Level INFO
if ($EmrClusterId) { Write-Log "  EMR Cluster ID: $EmrClusterId" -Level INFO }
if ($EmrMasterDns) { Write-Log "  EMR Master DNS: $EmrMasterDns" -Level INFO }

Write-Log "" -Level INFO
Write-Log "Bastion Host (Public Access):" -Level SUCCESS
if ($BastionPublicIp) { Write-Log "  Bastion Public IP: $BastionPublicIp" -Level SUCCESS }
if ($TrinoPublicUrl) { Write-Log "  Trino UI (Public): $TrinoPublicUrl" -Level SUCCESS }
if ($BastionSshCommand) { Write-Log "  SSH Command: $BastionSshCommand" -Level SUCCESS }

Write-Log "" -Level INFO
Write-Log "Resource tracking: temp\deployed-resources.txt" -Level SUCCESS
Write-Log "Deployment log: $LogFile" -Level SUCCESS
Write-Log "" -Level INFO

Write-Log "Cleaning up temporary files..." -Level DETAIL
Remove-Item "temp_deployment.tfvars" -ErrorAction SilentlyContinue
Remove-Item "ambari-emr.tfplan" -ErrorAction SilentlyContinue

Set-Location ".."

Write-Log "" -Level INFO
Write-Log "============================================================" -Level STAGE
Write-Log "READY FOR USE" -Level STAGE
Write-Log "============================================================" -Level STAGE
Write-Log "" -Level INFO
Write-Host "=========================================================================================================" -ForegroundColor Green
Write-Host "                              EMR CLUSTER DEPLOYMENT COMPLETE!                                         " -ForegroundColor Green
Write-Host "=========================================================================================================" -ForegroundColor Green
Write-Host ""
Write-Host "PUBLIC ACCESS (From Your Desktop):" -ForegroundColor Cyan
Write-Host "  Bastion Public IP:  $BastionPublicIp" -ForegroundColor Yellow
Write-Host "  Trino UI:           $TrinoPublicUrl" -ForegroundColor Yellow
Write-Host "  SSH Command:        $BastionSshCommand" -ForegroundColor Yellow
Write-Host ""
Write-Host "EMR Cluster Details:" -ForegroundColor Cyan
Write-Host "  Cluster ID:         $EmrClusterId" -ForegroundColor Gray
Write-Host "  Master DNS:         $EmrMasterDns (internal)" -ForegroundColor Gray
Write-Host ""
Write-Host "Next Steps:" -ForegroundColor Green
Write-Host "  1. Wait 5-10 minutes for full cluster initialization" -ForegroundColor White
Write-Host "  2. Open browser: $TrinoPublicUrl" -ForegroundColor White
Write-Host "  3. SSH to bastion: $BastionSshCommand" -ForegroundColor White
Write-Host "  4. From bastion, SSH to EMR: ssh hadoop@$EmrMasterDns" -ForegroundColor White
Write-Host "  5. Follow TESTING_GUIDE.md for component testing" -ForegroundColor White
Write-Host ""
Write-Host "Resources:" -ForegroundColor Cyan
Write-Host "  Deployment log:     $LogFile" -ForegroundColor Gray
Write-Host "  Resource tracking:  temp\deployed-resources.txt" -ForegroundColor Gray
Write-Host "  To cleanup:         .\ambari-purge-clean.ps1" -ForegroundColor Gray
Write-Host ""
Write-Host "=========================================================================================================" -ForegroundColor Green
Write-Host ""
Read-Host "Press Enter to continue"
