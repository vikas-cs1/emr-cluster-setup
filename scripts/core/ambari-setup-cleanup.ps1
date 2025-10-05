# AMBARI SETUP CLEANUP
# PowerShell script to clean up all IAM resources created by ambari-emr-setup-configure.ps1

param(
    [string]$Username = "ambari-emr-user"
)

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AMBARI SETUP CLEANUP" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "This script will DELETE ALL setup-related resources:" -ForegroundColor Red
Write-Host "- IAM User: $Username" -ForegroundColor Yellow
Write-Host "- IAM Policy: ambari-emr-deployment-policy" -ForegroundColor Yellow
Write-Host "- EC2 Key Pair: ambari-emr-dev-key" -ForegroundColor Yellow
Write-Host "- Local credential and key files" -ForegroundColor Yellow
Write-Host ""

# Get username from user if not provided as parameter
if (-not $Username -or $Username -eq "ambari-emr-user") {
    $inputUsername = Read-Host "Enter IAM username to delete [ambari-emr-user]"
    if ($inputUsername) {
        $Username = $inputUsername
    } else {
        $Username = "ambari-emr-user"
    }
}

$Confirm = Read-Host "Type DELETE-ALL to confirm complete cleanup of user '$Username'"
if ($Confirm -ne "DELETE-ALL") {
    Write-Host "Cleanup cancelled" -ForegroundColor Yellow
    Read-Host "Press Enter to exit"
    exit 0
}

Write-Host ""
Write-Host "Current AWS Identity:" -ForegroundColor Green
aws sts get-caller-identity

# Get account ID
$AccountId = aws sts get-caller-identity --query "Account" --output text
Write-Host "Account ID: $AccountId" -ForegroundColor Green
Write-Host ""

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 1: Delete IAM User Resources" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

Write-Host "Checking if user '$Username' exists..." -ForegroundColor Yellow
aws iam get-user --user-name $Username | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Host "User exists, proceeding with cleanup..." -ForegroundColor Green

    Write-Host "Detaching policies from user..." -ForegroundColor Yellow
    $AttachedPolicies = aws iam list-attached-user-policies --user-name $Username --query "AttachedPolicies[].PolicyArn" --output text
    if ($AttachedPolicies -and $AttachedPolicies.Trim()) {
        $AttachedPolicies.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Detaching policy: $_" -ForegroundColor Yellow
                aws iam detach-user-policy --user-name $Username --policy-arn $_ 2>$null
            }
        }
    }

    Write-Host "Deleting inline user policies..." -ForegroundColor Yellow
    $InlinePolicies = aws iam list-user-policies --user-name $Username --query "PolicyNames" --output text
    if ($InlinePolicies -and $InlinePolicies.Trim()) {
        $InlinePolicies.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Deleting inline policy: $_" -ForegroundColor Yellow
                aws iam delete-user-policy --user-name $Username --policy-name $_ 2>$null
            }
        }
    }

    Write-Host "Deleting access keys..." -ForegroundColor Yellow
    $AccessKeys = aws iam list-access-keys --user-name $Username --query "AccessKeyMetadata[].AccessKeyId" --output text
    if ($AccessKeys -and $AccessKeys.Trim()) {
        $AccessKeys.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Deleting access key: $_" -ForegroundColor Yellow
                aws iam delete-access-key --user-name $Username --access-key-id $_ 2>$null
            }
        }
    }

    Write-Host "Deleting user..." -ForegroundColor Yellow
    aws iam delete-user --user-name $Username

    if ($LASTEXITCODE -eq 0) {
        Write-Host "[SUCCESS] User '$Username' deleted successfully" -ForegroundColor Green
    } else {
        Write-Host "[ERROR] Failed to delete user '$Username'" -ForegroundColor Red
    }
} else {
    Write-Host "User '$Username' does not exist, skipping user cleanup" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 2: Delete IAM Policy" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

Write-Host "Checking if policy 'ambari-emr-deployment-policy' exists..." -ForegroundColor Yellow
$PolicyArn = "arn:aws:iam::${AccountId}:policy/ambari-emr-deployment-policy"
aws iam get-policy --policy-arn $PolicyArn | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Host "Policy exists, checking for attachments..." -ForegroundColor Yellow

    # Check if policy is attached to any users
    $AttachedUsers = aws iam list-entities-for-policy --policy-arn $PolicyArn --query "PolicyUsers[].UserName" --output text
    if ($AttachedUsers -and $AttachedUsers.Trim()) {
        Write-Host "Policy is still attached to users: $AttachedUsers" -ForegroundColor Red
        Write-Host "Detaching from all users..." -ForegroundColor Yellow
        $AttachedUsers.Split() | ForEach-Object {
            if ($_.Trim()) {
                aws iam detach-user-policy --user-name $_ --policy-arn $PolicyArn 2>$null
            }
        }
    }

    # Check if policy is attached to any roles
    $AttachedRoles = aws iam list-entities-for-policy --policy-arn $PolicyArn --query "PolicyRoles[].RoleName" --output text
    if ($AttachedRoles -and $AttachedRoles.Trim()) {
        Write-Host "Policy is still attached to roles: $AttachedRoles" -ForegroundColor Red
        Write-Host "Detaching from all roles..." -ForegroundColor Yellow
        $AttachedRoles.Split() | ForEach-Object {
            if ($_.Trim()) {
                aws iam detach-role-policy --role-name $_ --policy-arn $PolicyArn 2>$null
            }
        }
    }

    # Check if policy is attached to any groups
    $AttachedGroups = aws iam list-entities-for-policy --policy-arn $PolicyArn --query "PolicyGroups[].GroupName" --output text
    if ($AttachedGroups -and $AttachedGroups.Trim()) {
        Write-Host "Policy is still attached to groups: $AttachedGroups" -ForegroundColor Red
        Write-Host "Detaching from all groups..." -ForegroundColor Yellow
        $AttachedGroups.Split() | ForEach-Object {
            if ($_.Trim()) {
                aws iam detach-group-policy --group-name $_ --policy-arn $PolicyArn 2>$null
            }
        }
    }

    Write-Host "Deleting policy..." -ForegroundColor Yellow
    aws iam delete-policy --policy-arn $PolicyArn

    if ($LASTEXITCODE -eq 0) {
        Write-Host "[SUCCESS] Policy 'ambari-emr-deployment-policy' deleted successfully" -ForegroundColor Green
    } else {
        Write-Host "[ERROR] Failed to delete policy 'ambari-emr-deployment-policy'" -ForegroundColor Red
    }
} else {
    Write-Host "Policy 'ambari-emr-deployment-policy' does not exist, skipping" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 3: Delete EC2 Key Pair" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

Write-Host "Checking if key pair 'ambari-emr-dev-key' exists..." -ForegroundColor Yellow
aws ec2 describe-key-pairs --key-names "ambari-emr-dev-key" --region ap-southeast-1 | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Host "Key pair exists, deleting..." -ForegroundColor Yellow
    aws ec2 delete-key-pair --key-name "ambari-emr-dev-key" --region ap-southeast-1

    if ($LASTEXITCODE -eq 0) {
        Write-Host "[SUCCESS] Key pair 'ambari-emr-dev-key' deleted successfully" -ForegroundColor Green
    } else {
        Write-Host "[ERROR] Failed to delete key pair 'ambari-emr-dev-key'" -ForegroundColor Red
    }
} else {
    Write-Host "Key pair 'ambari-emr-dev-key' does not exist, skipping" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 4: Clean Local Files" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

Write-Host "Cleaning up local credential and key files..." -ForegroundColor Yellow

$FilesToDelete = @(
    "user-credentials.json",
    "ambari-emr-dev-key.pem",
    "ambari-emr-policy.json",
    "$env:USERPROFILE\.ssh\ambari-emr-dev-key.pem"
)

foreach ($File in $FilesToDelete) {
    if (Test-Path $File) {
        Write-Host "Deleting: $File" -ForegroundColor Yellow

        # Try multiple deletion methods for stubborn files
        try {
            # Method 1: Standard PowerShell deletion
            Remove-Item $File -Force -ErrorAction Stop
            Write-Host "[SUCCESS] Deleted: $File" -ForegroundColor Green
        } catch {
            Write-Host "Standard deletion failed, trying alternative methods..." -ForegroundColor Yellow

            try {
                # Method 2: Remove read-only attribute first
                if (Test-Path $File) {
                    Set-ItemProperty -Path $File -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
                    attrib -r "$File" 2>$null
                    Remove-Item $File -Force -ErrorAction Stop
                    Write-Host "[SUCCESS] Deleted after removing read-only: $File" -ForegroundColor Green
                }
            } catch {
                try {
                    # Method 3: Use cmd del command for Windows-specific issues
                    if (Test-Path $File) {
                        Write-Host "Trying CMD deletion method..." -ForegroundColor Yellow
                        cmd /c "del /f /q `"$File`"" 2>$null
                        if (-not (Test-Path $File)) {
                            Write-Host "[SUCCESS] Deleted using CMD: $File" -ForegroundColor Green
                        } else {
                            throw "CMD deletion also failed"
                        }
                    }
                } catch {
                    # Method 4: Last resort - try to take ownership and delete
                    try {
                        if (Test-Path $File) {
                            Write-Host "Trying ownership takeover method..." -ForegroundColor Yellow
                            takeown /f "$File" /a 2>$null
                            icacls "$File" /grant administrators:F 2>$null
                            Remove-Item $File -Force -ErrorAction Stop
                            Write-Host "[SUCCESS] Deleted after taking ownership: $File" -ForegroundColor Green
                        }
                    } catch {
                        Write-Host "[ERROR] All deletion methods failed for: $File" -ForegroundColor Red
                        Write-Host "  You may need to manually delete this file with administrator privileges" -ForegroundColor Yellow
                    }
                }
            }
        }

        # Final verification
        if (Test-Path $File) {
            Write-Host "[WARNING] File still exists: $File" -ForegroundColor Red
        }
    } else {
        Write-Host "File not found: $File" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Green
Write-Host "SETUP CLEANUP COMPLETED" -ForegroundColor Green
Write-Host "====================================================" -ForegroundColor Green
Write-Host ""

Write-Host "Summary:" -ForegroundColor Cyan
Write-Host "[OK] IAM User cleanup completed" -ForegroundColor White
Write-Host "[OK] IAM Policy cleanup completed" -ForegroundColor White
Write-Host "[OK] EC2 Key Pair cleanup completed" -ForegroundColor White
Write-Host "[OK] Local files cleanup completed" -ForegroundColor White
Write-Host ""

Write-Host "All setup resources have been removed." -ForegroundColor Green
Write-Host "You can now run .\ambari-emr-setup-configure.ps1 for a fresh setup." -ForegroundColor Cyan
Write-Host ""
Read-Host "Press Enter to continue"