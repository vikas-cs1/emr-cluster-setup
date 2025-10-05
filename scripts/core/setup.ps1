# AMBARI EMR CORE SETUP SCRIPT
# PowerShell script to create IAM user, policy, and EC2 key pair
# This script is called by the environment wrapper scripts

param(
    [Parameter(Mandatory=$true)]
    [hashtable]$Config,

    [string]$Username = ""
)

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AMBARI EMR SETUP AND CONFIGURATION" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "This script will create an IAM user for EMR deployment" -ForegroundColor Yellow
Write-Host "with the required permissions and EC2 key pair." -ForegroundColor Yellow
Write-Host ""

# Use username from config or parameter
if (-not $Username) {
    $Username = $Config.DefaultUsername
}

Write-Host "Environment: $($Config.Environment)" -ForegroundColor Green
Write-Host "Region: $($Config.Region)" -ForegroundColor Green
Write-Host "Username: $Username" -ForegroundColor Green

# Get project root - go up two levels from scripts/core to reach project root
$ScriptRoot = $PSScriptRoot
if (-not $ScriptRoot) {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
}
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent
Write-Host "Project root: $ProjectRoot" -ForegroundColor Gray

# Ensure we're working from project root
Set-Location $ProjectRoot

# Ensure required directories exist (using absolute paths)
Write-Host "Ensuring required directories exist..." -ForegroundColor Yellow
@('keys', 'temp') | ForEach-Object {
    $DirPath = Join-Path $ProjectRoot $_
    if (-not (Test-Path $DirPath)) {
        New-Item -ItemType Directory -Path $DirPath -Force | Out-Null
        Write-Host "Created directory: $DirPath" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Current AWS Identity:" -ForegroundColor Green
aws sts get-caller-identity

# Get account ID
$AccountId = aws sts get-caller-identity --query "Account" --output text
Write-Host "Account ID: $AccountId" -ForegroundColor Green
Write-Host ""

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 1: Create IAM Policy" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Creating comprehensive EMR deployment policy..." -ForegroundColor Yellow

# Create policy JSON directly as a string to avoid PowerShell conversion issues
$PolicyJsonString = @'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "iam:*",
        "ec2:*",
        "emr:*",
        "s3:*",
        "rds:*",
        "ecs:*",
        "logs:*",
        "secretsmanager:*",
        "elbv2:*",
        "application-autoscaling:*",
        "elasticloadbalancing:*"
      ],
      "Resource": "*"
    }
  ]
}
'@

# Write JSON without BOM to avoid policy parsing errors
$PolicyFilePath = Join-Path $ProjectRoot "ambari-emr-policy.json"
[System.IO.File]::WriteAllText($PolicyFilePath, $PolicyJsonString, [System.Text.UTF8Encoding]::new($false))

Write-Host "Policy file created at: $PolicyFilePath" -ForegroundColor Green
if (Test-Path $PolicyFilePath) {
    Write-Host "Verifying policy file contents..." -ForegroundColor Yellow
    $FileContent = Get-Content $PolicyFilePath -Raw
    Write-Host "File size: $($FileContent.Length) characters" -ForegroundColor Gray
    Write-Host "Policy file verified, creating IAM policy..." -ForegroundColor Yellow
    aws iam create-policy --policy-name $($Config.PolicyName) --policy-document file://ambari-emr-policy.json
} else {
    Write-Host "ERROR: Policy file was not created successfully" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}

if ($LASTEXITCODE -ne 0) {
    Write-Host "Policy creation failed, checking if it already exists..." -ForegroundColor Yellow
    aws iam get-policy --policy-arn "arn:aws:iam::${AccountId}:policy/$($Config.PolicyName)" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: Policy creation failed and policy does not exist. Exiting." -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit 1
    } else {
        Write-Host "Policy already exists, continuing..." -ForegroundColor Green
    }
} else {
    Write-Host "Policy created successfully!" -ForegroundColor Green
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 2: Create IAM User" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Creating IAM user: $Username" -ForegroundColor Yellow

aws iam create-user --user-name $Username --path /

if ($LASTEXITCODE -ne 0) {
    Write-Host "User creation failed, checking if user already exists..." -ForegroundColor Yellow
    aws iam get-user --user-name $Username | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: User creation failed and user does not exist. Exiting." -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit 1
    } else {
        Write-Host "User already exists, continuing..." -ForegroundColor Green
    }
} else {
    Write-Host "User created successfully!" -ForegroundColor Green
}

Write-Host "Creating access key for user..." -ForegroundColor Yellow
$AccessKeyJson = aws iam create-access-key --user-name $Username --output json

if ($LASTEXITCODE -ne 0) {
    Write-Host "ERROR: Failed to create access key - user might already have 2 keys" -ForegroundColor Red
    Write-Host "Listing existing access keys:" -ForegroundColor Yellow
    aws iam list-access-keys --user-name $Username --output table
    Read-Host "Press Enter to exit"
    exit 1
}

# Save and parse credentials
$AccessKeyJson | Out-File -FilePath (Join-Path $ProjectRoot "temp\user-credentials.json") -Encoding UTF8
$Credentials = $AccessKeyJson | ConvertFrom-Json
$AccessKeyId = $Credentials.AccessKey.AccessKeyId
$SecretAccessKey = $Credentials.AccessKey.SecretAccessKey

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 3: Attach Policy to User" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Attaching policy to user..." -ForegroundColor Yellow

aws iam attach-user-policy --user-name $Username --policy-arn "arn:aws:iam::${AccountId}:policy/$($Config.PolicyName)"

if ($LASTEXITCODE -ne 0) {
    Write-Host "ERROR: Failed to attach policy" -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
} else {
    Write-Host "Policy attached successfully!" -ForegroundColor Green
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 4: Create S3 Bucket" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Creating S3 bucket for persistent logs and data..." -ForegroundColor Yellow

# Create S3 bucket for logs and data (persistent across deployments)
$BucketName = $Config.S3BucketName
Write-Host "Bucket name: $BucketName" -ForegroundColor Green

# Check if bucket already exists
Write-Host "Checking if S3 bucket exists..." -ForegroundColor Yellow
$BucketExists = aws s3api head-bucket --bucket $BucketName --region $Config.Region 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "S3 bucket already exists: $BucketName" -ForegroundColor Green

    # Check if we own the bucket
    $BucketLocation = aws s3api get-bucket-location --bucket $BucketName --region $Config.Region --query "LocationConstraint" --output text 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Bucket ownership confirmed" -ForegroundColor Green
        Write-Host "Bucket region: $($BucketLocation -replace 'null', $Config.Region)" -ForegroundColor Green

        # Ensure versioning is disabled on existing bucket
        Write-Host "Ensuring bucket versioning is disabled..." -ForegroundColor Yellow
        $VersioningStatus = aws s3api get-bucket-versioning --bucket $BucketName --region $Config.Region --query "Status" --output text 2>$null
        if ($VersioningStatus -eq "Enabled") {
            Write-Host "  Current status: Enabled - Suspending versioning..." -ForegroundColor Yellow
            aws s3api put-bucket-versioning --bucket $BucketName --versioning-configuration Status=Suspended --region $Config.Region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  [OK] Bucket versioning suspended" -ForegroundColor Green
                Write-Host "      Note: Existing versions are preserved but no new versions will be created" -ForegroundColor Gray
            } else {
                Write-Host "  [WARNING] Could not suspend versioning" -ForegroundColor Yellow
            }
        } elseif ($VersioningStatus -eq "Suspended") {
            Write-Host "  [OK] Bucket versioning is already suspended" -ForegroundColor Green
        } else {
            Write-Host "  [OK] Bucket versioning is not enabled" -ForegroundColor Green
        }
    } else {
        Write-Host "[ERROR] Cannot access bucket - it may be owned by another account" -ForegroundColor Red
        Write-Host "Please choose a different bucket name in the environment configuration" -ForegroundColor Yellow
        Read-Host "Press Enter to exit"
        exit 1
    }
} else {
    Write-Host "Creating new S3 bucket: $BucketName" -ForegroundColor Yellow

    # Create bucket with proper region handling
    if ($Config.Region -eq "us-east-1") {
        # us-east-1 doesn't need location constraint
        aws s3api create-bucket --bucket $BucketName --region $Config.Region 2>$null
    } else {
        # Other regions need location constraint
        aws s3api create-bucket --bucket $BucketName --region $Config.Region --create-bucket-configuration LocationConstraint=$($Config.Region) 2>$null
    }
    
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] S3 bucket created successfully" -ForegroundColor Green
    } else {
        Write-Host "[ERROR] Failed to create S3 bucket" -ForegroundColor Red
        Write-Host "This could be due to:" -ForegroundColor Yellow
        Write-Host "  - Bucket name already taken globally" -ForegroundColor Yellow
        Write-Host "  - Insufficient permissions" -ForegroundColor Yellow
        Write-Host "  - AWS service issues" -ForegroundColor Yellow
        Read-Host "Press Enter to exit"
        exit 1
    }
    
    # Configure bucket settings
    Write-Host "Configuring bucket settings..." -ForegroundColor Yellow

    # Disable versioning (to avoid accumulating versions and simplify cleanup)
    Write-Host "Ensuring bucket versioning is disabled..." -ForegroundColor Yellow
    aws s3api put-bucket-versioning --bucket $BucketName --versioning-configuration Status=Suspended --region $Config.Region 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Bucket versioning disabled (suspended)" -ForegroundColor Green
        Write-Host "    - This prevents version accumulation and simplifies cleanup" -ForegroundColor Gray
    } else {
        Write-Host "[WARNING] Could not disable versioning (may already be disabled)" -ForegroundColor Yellow
    }
    
    # Enable server-side encryption
    $EncryptionConfig = @{
        Rules = @(
            @{
                ApplyServerSideEncryptionByDefault = @{
                    SSEAlgorithm = "AES256"
                }
                BucketKeyEnabled = $true
            }
        )
    } | ConvertTo-Json -Depth 5 -Compress
    
    $EncryptionConfigPath = Join-Path $ProjectRoot "temp-encryption-config.json"
    $EncryptionConfig | Out-File -FilePath $EncryptionConfigPath -Encoding UTF8
    aws s3api put-bucket-encryption --bucket $BucketName --server-side-encryption-configuration file://$EncryptionConfigPath --region $Config.Region 2>$null
    Remove-Item $EncryptionConfigPath -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Bucket encryption enabled" -ForegroundColor Green
    }
    
    # Block public access
    aws s3api put-public-access-block --bucket $BucketName --public-access-block-configuration "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true" --region $Config.Region 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Public access blocked" -ForegroundColor Green
    }
    
    # Add bucket tagging
    $Tags = @()
    foreach ($TagKey in $Config.Tags.Keys) {
        $Tags += @{
            Key = $TagKey
            Value = $Config.Tags[$TagKey]
        }
    }
    $Tags += @{
        Key = "Purpose"
        Value = "EMR-Logs-Storage"
    }
    
    $TaggingConfig = @{
        TagSet = $Tags
    } | ConvertTo-Json -Depth 5 -Compress
    
    $TaggingConfigPath = Join-Path $ProjectRoot "temp-tagging-config.json"
    $TaggingConfig | Out-File -FilePath $TaggingConfigPath -Encoding UTF8
    aws s3api put-bucket-tagging --bucket $BucketName --tagging file://$TaggingConfigPath --region $Config.Region 2>$null
    Remove-Item $TaggingConfigPath -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Bucket tagged successfully" -ForegroundColor Green
    }
    
    # Configure lifecycle policy to clean up incomplete multipart uploads
    Write-Host "Configuring lifecycle policy for multipart upload cleanup..." -ForegroundColor Yellow
    $LifecycleConfig = @{
        Rules = @(
            @{
                ID = "MultipartUploadCleanup"
                Status = "Enabled"
                Filter = @{
                    Prefix = ""
                }
                AbortIncompleteMultipartUpload = @{
                    DaysAfterInitiation = 1
                }
            }
        )
    } | ConvertTo-Json -Depth 10 -Compress

    $LifecycleConfigPath = Join-Path $ProjectRoot "temp-lifecycle-config.json"
    $LifecycleConfig | Out-File -FilePath $LifecycleConfigPath -Encoding UTF8
    aws s3api put-bucket-lifecycle-configuration --bucket $BucketName --lifecycle-configuration file://$LifecycleConfigPath --region $Config.Region 2>$null
    Remove-Item $LifecycleConfigPath -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Lifecycle policy configured" -ForegroundColor Green
        Write-Host "    - Incomplete multipart uploads deleted after 1 day" -ForegroundColor Gray
    } else {
        Write-Host "[WARNING] Lifecycle policy configuration failed (not critical)" -ForegroundColor Yellow
    }
}

# Create initial folder structure for organized log storage
Write-Host "Creating initial folder structure..." -ForegroundColor Yellow
$FolderStructure = @(
    "emr-logs/",
    "emr-logs/$($Config.Environment)/",
    "application-logs/",
    "application-logs/$($Config.Environment)/",
    "backup/",
    "backup/$($Config.Environment)/",
    "data-migration/",
    "data-migration/$($Config.Environment)/"
)

foreach ($Folder in $FolderStructure) {
    # Create empty object to represent folder
    $EmptyContent = ""
    $TempEmptyFile = Join-Path $ProjectRoot "temp-empty-file"
    $EmptyContent | Out-File -FilePath $TempEmptyFile -Encoding UTF8 -NoNewline
    aws s3 cp $TempEmptyFile "s3://$BucketName/$Folder.gitkeep" --region $Config.Region 2>$null
}
$TempEmptyFile = Join-Path $ProjectRoot "temp-empty-file"
Remove-Item $TempEmptyFile -ErrorAction SilentlyContinue

Write-Host "[OK] S3 bucket setup complete: $BucketName" -ForegroundColor Green
Write-Host "   - Region: $($Config.Region)" -ForegroundColor Green
Write-Host "   - Versioning: Disabled (simplified cleanup)" -ForegroundColor Green
Write-Host "   - Encryption: AES256" -ForegroundColor Green
Write-Host "   - Public Access: Blocked" -ForegroundColor Green
Write-Host "   - Lifecycle: Incomplete uploads cleaned after 1 day" -ForegroundColor Green
Write-Host "   - Initial folders created" -ForegroundColor Green

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 5: Create EC2 Key Pair" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Creating EC2 key pair for EMR access..." -ForegroundColor Yellow

$KeyPairResult = aws ec2 create-key-pair --key-name "$($Config.KeyPairName)" --query "KeyMaterial" --output text --region $($Config.Region)

if ($LASTEXITCODE -ne 0) {
    Write-Host "Key pair creation failed, checking if it already exists..." -ForegroundColor Yellow
    aws ec2 describe-key-pairs --key-names "$($Config.KeyPairName)" --region $($Config.Region) | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: Key pair does not exist and creation failed. Exiting." -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit 1
    } else {
        Write-Host "Key pair '$($Config.KeyPairName)' already exists, continuing..." -ForegroundColor Green
    }
} else {
    # Save key pair to file with proper formatting for SSH compatibility
    Write-Host "Formatting PEM key for SSH compatibility..." -ForegroundColor Yellow
    
    # Function to format PEM key properly
    function Format-PemKey {
        param([string]$KeyContent)
        
        # Remove all existing line breaks first
        $CleanContent = $KeyContent -replace "`r`n", "" -replace "`n", "" -replace "`r", ""
        
        # Extract the key data between BEGIN and END markers
        if ($CleanContent -match '-----BEGIN RSA PRIVATE KEY-----(.*?)-----END RSA PRIVATE KEY-----') {
            $KeyData = $Matches[1]
            
            # Split the key data into 64-character lines
            $Lines = @()
            for ($i = 0; $i -lt $KeyData.Length; $i += 64) {
                $Length = [Math]::Min(64, $KeyData.Length - $i)
                $Lines += $KeyData.Substring($i, $Length)
            }
            
            # Reconstruct with proper PEM format
            $FormattedKey = "-----BEGIN RSA PRIVATE KEY-----`n"
            $FormattedKey += ($Lines -join "`n")
            $FormattedKey += "`n-----END RSA PRIVATE KEY-----"
            
            return $FormattedKey
        } else {
            throw "Invalid PEM key format received from AWS"
        }
    }
    
    # Format and save the key
    try {
        $FormattedKey = Format-PemKey -KeyContent $KeyPairResult

        # Write with UTF-8 without BOM and Unix line endings
        $Utf8NoBom = New-Object System.Text.UTF8Encoding $false
        $KeyFilePath = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem"
        [System.IO.File]::WriteAllText($KeyFilePath, $FormattedKey, $Utf8NoBom)

        # Validate the formatted key
        Write-Host "Validating SSH key format..." -ForegroundColor Yellow
        $ValidationResult = & ssh-keygen -l -f $KeyFilePath 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Key pair created and validated successfully!" -ForegroundColor Green
            Write-Host "SSH key validation: $ValidationResult" -ForegroundColor Green
        } else {
            Write-Host "Warning: Key validation failed, but key was saved" -ForegroundColor Yellow
        }

        # Set restrictive permissions (Windows equivalent of chmod 600)
        try {
            $Acl = Get-Acl $KeyFilePath
            $Acl.SetAccessRuleProtection($true, $false)
            $Acl.Access | ForEach-Object { $Acl.RemoveAccessRule($_) | Out-Null }

            $CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            $AccessRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $CurrentUser,
                "Read",
                "Allow"
            )
            $Acl.AddAccessRule($AccessRule)
            Set-Acl -Path $KeyFilePath -AclObject $Acl

            Write-Host "PEM file permissions set to read-only for current user ($CurrentUser)" -ForegroundColor Green
        } catch {
            Write-Host "Warning: Could not set restrictive permissions (not critical): $_" -ForegroundColor Yellow
        }

    } catch {
        Write-Host "Error formatting PEM key: $_" -ForegroundColor Red
        Write-Host "Using fallback method..." -ForegroundColor Yellow

        # Fallback: save as-is but ensure proper line endings
        $KeyFilePath = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem"
        $KeyPairResult | Out-File -FilePath $KeyFilePath -Encoding UTF8 -NoNewline
        Write-Host "Key saved with fallback method" -ForegroundColor Yellow
    }

    # Final validation and key information
    Write-Host ""
    Write-Host "PEM FILE CREATED - VERY IMPORTANT!" -ForegroundColor Yellow
    $KeyFilePath = Join-Path $ProjectRoot "keys\$($Config.KeyPairName).pem"
    Write-Host "File: $KeyFilePath" -ForegroundColor White
    Write-Host "This file is REQUIRED for SSH access to your EMR cluster!" -ForegroundColor Red

    # Final comprehensive validation
    Write-Host ""
    Write-Host "Performing final SSH key validation..." -ForegroundColor Yellow

    try {
        # Check file exists and has content
        if (Test-Path $KeyFilePath) {
            $KeyFileInfo = Get-Item $KeyFilePath
            Write-Host "[OK] Key file exists (Size: $($KeyFileInfo.Length) bytes)" -ForegroundColor Green

            # Check permissions (Windows)
            $Acl = Get-Acl $KeyFilePath
            $AccessRules = $Acl.Access | Where-Object { $_.AccessControlType -eq "Allow" -and $_.FileSystemRights -match "Read" }
            Write-Host "[OK] Key permissions: $($AccessRules.Count) access rule(s)" -ForegroundColor Green

            # Check key format by reading first and last line
            $KeyContent = Get-Content $KeyFilePath
            if ($KeyContent[0] -eq "-----BEGIN RSA PRIVATE KEY-----" -and $KeyContent[-1] -eq "-----END RSA PRIVATE KEY-----") {
                Write-Host "[OK] Key format appears valid (proper PEM headers)" -ForegroundColor Green
                Write-Host "[OK] Key has $($KeyContent.Count) lines" -ForegroundColor Green
            } else {
                Write-Host "[WARN] Key format may be incorrect" -ForegroundColor Yellow
            }

        } else {
            Write-Host "[ERROR] Key file was not created!" -ForegroundColor Red
        }

    } catch {
        Write-Host "[WARN] Could not validate key file: $_" -ForegroundColor Yellow
    }

    Write-Host ""

    $BackupChoice = Read-Host "Copy PEM file to $env:USERPROFILE\.ssh\ ? (Y/n)"
    if ($BackupChoice -ne "n" -and $BackupChoice -ne "N") {
        $SshDir = "$env:USERPROFILE\.ssh"
        if (-not (Test-Path $SshDir)) {
            New-Item -Path $SshDir -ItemType Directory -Force | Out-Null
        }
        try {
            Copy-Item $KeyFilePath "$SshDir\$($Config.KeyPairName).pem" -Force
            Write-Host "PEM file backed up successfully" -ForegroundColor Green
        } catch {
            Write-Host "Failed to backup PEM file: $_" -ForegroundColor Red
        }
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Green
Write-Host "SETUP COMPLETE" -ForegroundColor Green
Write-Host "====================================================" -ForegroundColor Green
Write-Host ""
Write-Host "User created: $Username" -ForegroundColor White
Write-Host "Policy: $($Config.PolicyName)" -ForegroundColor White
Write-Host "Account ID: $AccountId" -ForegroundColor White
Write-Host ""

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AWS CREDENTIALS - COPY THESE VALUES" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Access Key ID: $AccessKeyId" -ForegroundColor Yellow
Write-Host "Secret Access Key: $SecretAccessKey" -ForegroundColor Yellow
Write-Host "Default Region: $($Config.Region)" -ForegroundColor Yellow
Write-Host ""

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "NEXT STEPS" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "1. Configure AWS CLI:" -ForegroundColor White
Write-Host "   aws configure --profile $Username" -ForegroundColor Yellow
Write-Host ""
Write-Host "2. Test configuration:" -ForegroundColor White
Write-Host "   aws sts get-caller-identity --profile $Username" -ForegroundColor Yellow
Write-Host ""
Write-Host "3. Run deployment:" -ForegroundColor White
Write-Host "   .\ambari-emr-deploy.ps1" -ForegroundColor Yellow
Write-Host ""

# .gitignore is already properly configured with new directory structure

Write-Host "Clean up temporary files..." -ForegroundColor Yellow
Remove-Item (Join-Path $ProjectRoot "temp\ambari-emr-policy.json") -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "Setup complete! Press any key to continue..." -ForegroundColor Green
Read-Host
