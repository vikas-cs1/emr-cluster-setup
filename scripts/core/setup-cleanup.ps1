# AMBARI SETUP RESOURCES CLEANUP SCRIPT - SIMPLE VERSION
# PowerShell script to clean up resources created by setup.ps1

param(
    [Parameter(Mandatory=$true)]
    [hashtable]$Config,
    
    [switch]$DryRun,
    [switch]$Force,
    [string]$Username = ""
)

# Use username from config if not provided
if (-not $Username) {
    $Username = $Config.DefaultUsername
}

Write-Host "====================================================" -ForegroundColor Red
Write-Host "AMBARI SETUP RESOURCES CLEANUP" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red
Write-Host ""
Write-Host "Environment: $($Config.Environment)" -ForegroundColor Yellow
Write-Host "Region: $($Config.Region)" -ForegroundColor Yellow
Write-Host "Key Pair: $($Config.KeyPairName)" -ForegroundColor Yellow
Write-Host "Policy: $($Config.PolicyName)" -ForegroundColor Yellow
Write-Host "IAM User: $Username" -ForegroundColor Yellow
Write-Host ""

if ($DryRun) {
    Write-Host "DRY RUN MODE - Showing what would be deleted" -ForegroundColor Cyan
    Write-Host ""
} else {
    Write-Host "WARNING: This will permanently delete setup resources!" -ForegroundColor Red
    Write-Host ""
    
    if (-not $Force) {
        $Confirm = Read-Host "Type 'DELETE SETUP' to confirm"
        if ($Confirm -ne "DELETE SETUP") {
            Write-Host "Cleanup cancelled" -ForegroundColor Yellow
            return
        }
    }
}

# Get AWS account ID
Write-Host "Getting AWS account information..." -ForegroundColor Yellow
$AccountId = aws sts get-caller-identity --query "Account" --output text

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 1: Remove S3 Bucket and Contents" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

$BucketName = $Config.S3BucketName
Write-Host "Target S3 Bucket: $BucketName" -ForegroundColor Yellow

if ($DryRun) {
    Write-Host "[DRY RUN] Would check for S3 bucket: $BucketName" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would delete all objects and versions in bucket" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would delete bucket itself" -ForegroundColor Cyan
} else {
    Write-Host "Checking if S3 bucket exists..." -ForegroundColor Yellow
    $BucketExists = aws s3api head-bucket --bucket $BucketName --region $Config.Region 2>$null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Host "S3 bucket exists, proceeding with deletion..." -ForegroundColor Yellow
        
        # Check bucket ownership first
        $BucketLocation = aws s3api get-bucket-location --bucket $BucketName --region $Config.Region --query "LocationConstraint" --output text 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[!] Cannot access bucket - it may be owned by another account" -ForegroundColor Red
            Write-Host "    Skipping S3 bucket deletion" -ForegroundColor Yellow
        } else {
            Write-Host "Bucket ownership confirmed" -ForegroundColor Green
            
            # Step 1: Check if versioning is enabled
            Write-Host "Checking bucket versioning status..." -ForegroundColor Yellow
            $VersioningStatus = aws s3api get-bucket-versioning --bucket $BucketName --region $Config.Region --query "Status" --output text 2>$null
            Write-Host "  Versioning status: $($VersioningStatus -replace '^$', 'Not Enabled')" -ForegroundColor Gray

            # Step 2: Delete all objects and versions (required for bucket deletion)
            Write-Host "Deleting all objects from bucket..." -ForegroundColor Yellow
            Write-Host "  This may take several minutes for large buckets..." -ForegroundColor Gray

            # Use S3 rm to efficiently clear bucket (handles non-versioned objects)
            Write-Host "  Removing current objects..." -ForegroundColor Gray
            aws s3 rm "s3://$BucketName" --recursive --region $Config.Region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  [OK] Current objects removed" -ForegroundColor Green
            }
            
            # Bulk delete all object versions and delete markers (much faster)
            Write-Host "Bulk deleting object versions and delete markers with pagination..." -ForegroundColor Gray

            # Function to bulk delete objects in batches of 1000
            function Remove-S3ObjectsBulk {
                param($Objects, $BucketName, $Region, $ObjectType)

                if (-not $Objects -or $Objects.Count -eq 0) {
                    Write-Host "    [i] No $ObjectType to delete" -ForegroundColor Gray
                    return 0
                }

                Write-Host "    [i] Processing $($Objects.Count) $ObjectType..." -ForegroundColor Yellow
                $BatchSize = 1000
                $DeletedCount = 0
                $ErrorCount = 0

                for ($i = 0; $i -lt $Objects.Count; $i += $BatchSize) {
                    $Batch = $Objects[$i..([Math]::Min($i + $BatchSize - 1, $Objects.Count - 1))]

                    # Create delete request structure
                    $DeleteRequest = @{
                        Objects = @()
                        Quiet = $false
                    }

                    foreach ($Object in $Batch) {
                        # Only include VersionId if it's not null or "null" string
                        $DeleteObj = @{ Key = $Object.Key }
                        if ($Object.VersionId -and $Object.VersionId -ne "null") {
                            $DeleteObj.VersionId = $Object.VersionId
                        }
                        $DeleteRequest.Objects += $DeleteObj
                    }

                    # Convert to JSON and save to temp file without BOM
                    $DeleteJson = @{ Delete = $DeleteRequest } | ConvertTo-Json -Depth 5 -Compress
                    $TempFile = [System.IO.Path]::GetTempFileName()
                    $Utf8NoBom = New-Object System.Text.UTF8Encoding $false
                    [System.IO.File]::WriteAllText($TempFile, $DeleteJson, $Utf8NoBom)

                    # Execute bulk delete
                    $DeleteResult = aws s3api delete-objects --bucket $BucketName --delete "file://$TempFile" --region $Region 2>&1
                    $DeleteSuccess = $LASTEXITCODE -eq 0

                    Remove-Item $TempFile -ErrorAction SilentlyContinue

                    if ($DeleteSuccess) {
                        $DeletedCount += $Batch.Count
                        Write-Host "    [+] Deleted batch: $DeletedCount / $($Objects.Count) $ObjectType" -ForegroundColor Green
                    } else {
                        $ErrorCount += $Batch.Count
                        Write-Host "    [!] Failed to delete batch, errors may have occurred" -ForegroundColor Yellow
                        Write-Host "    Error: $DeleteResult" -ForegroundColor Red
                    }
                }

                if ($ErrorCount -gt 0) {
                    Write-Host "    [!] Warning: $ErrorCount $ObjectType may not have been deleted" -ForegroundColor Yellow
                }

                return $DeletedCount
            }

            # Function to get ALL versions and delete markers with pagination
            function Get-AllS3ObjectVersions {
                param($BucketName, $Region, $ObjectType)

                $AllObjects = @()
                $KeyMarker = $null
                $VersionIdMarker = $null
                $PageCount = 0

                Write-Host "  Fetching all $ObjectType (with pagination)..." -ForegroundColor Gray

                do {
                    $PageCount++

                    # Build command arguments as array
                    $CmdArgs = @(
                        "s3api", "list-object-versions",
                        "--bucket", $BucketName,
                        "--region", $Region,
                        "--max-items", "1000",
                        "--output", "json"
                    )

                    if ($KeyMarker) {
                        $CmdArgs += "--key-marker"
                        $CmdArgs += $KeyMarker
                    }
                    if ($VersionIdMarker) {
                        $CmdArgs += "--version-id-marker"
                        $CmdArgs += $VersionIdMarker
                    }

                    # Execute command and capture output
                    $Result = & aws $CmdArgs 2>$null

                    if (-not $Result -or $Result.Trim() -eq "" -or $Result.Trim() -eq "null") {
                        break
                    }

                    try {
                        $ParsedResult = $Result | ConvertFrom-Json
                    } catch {
                        Write-Host "    [!] Failed to parse JSON response" -ForegroundColor Red
                        break
                    }

                    # Extract objects based on type
                    if ($ObjectType -eq "Versions" -and $ParsedResult.Versions) {
                        $Objects = $ParsedResult.Versions | ForEach-Object {
                            @{ Key = $_.Key; VersionId = $_.VersionId }
                        }
                        $AllObjects += $Objects
                        Write-Host "    Page $PageCount : Found $($Objects.Count) versions (Total: $($AllObjects.Count))" -ForegroundColor DarkGray
                    }
                    elseif ($ObjectType -eq "DeleteMarkers" -and $ParsedResult.DeleteMarkers) {
                        $Objects = $ParsedResult.DeleteMarkers | ForEach-Object {
                            @{ Key = $_.Key; VersionId = $_.VersionId }
                        }
                        $AllObjects += $Objects
                        Write-Host "    Page $PageCount : Found $($Objects.Count) delete markers (Total: $($AllObjects.Count))" -ForegroundColor DarkGray
                    }

                    # Check for pagination markers
                    $IsTruncated = $ParsedResult.IsTruncated -eq $true
                    if ($IsTruncated) {
                        $KeyMarker = $ParsedResult.NextKeyMarker
                        $VersionIdMarker = $ParsedResult.NextVersionIdMarker
                    } else {
                        break
                    }

                    # Safety check to prevent infinite loops
                    if ($PageCount -gt 10000) {
                        Write-Host "    [!] Safety limit reached (10000 pages), stopping pagination" -ForegroundColor Red
                        break
                    }

                } while ($IsTruncated)

                Write-Host "  [i] Total $ObjectType found: $($AllObjects.Count)" -ForegroundColor Cyan
                return $AllObjects
            }

            # Only fetch and delete versions if versioning is/was enabled
            if ($VersioningStatus -eq "Enabled" -or $VersioningStatus -eq "Suspended") {
                Write-Host "  Bucket has versioning enabled/suspended, checking for versions..." -ForegroundColor Yellow

                # Get ALL versions and delete markers with proper pagination
                $AllVersions = Get-AllS3ObjectVersions -BucketName $BucketName -Region $Config.Region -ObjectType "Versions"
                $AllDeleteMarkers = Get-AllS3ObjectVersions -BucketName $BucketName -Region $Config.Region -ObjectType "DeleteMarkers"

                # Bulk delete all versions and delete markers
                if ($AllVersions.Count -gt 0 -or $AllDeleteMarkers.Count -gt 0) {
                    $DeletedVersions = Remove-S3ObjectsBulk -Objects $AllVersions -BucketName $BucketName -Region $Config.Region -ObjectType "versions"
                    $DeletedMarkers = Remove-S3ObjectsBulk -Objects $AllDeleteMarkers -BucketName $BucketName -Region $Config.Region -ObjectType "delete markers"

                    Write-Host ""
                    Write-Host "  [SUMMARY] Deleted $DeletedVersions versions and $DeletedMarkers delete markers" -ForegroundColor Green
                } else {
                    Write-Host "  [i] No versions or delete markers found" -ForegroundColor Green
                }
            } else {
                Write-Host "  [i] Versioning not enabled, skipping version cleanup" -ForegroundColor Green
            }
            
            # Step 2: Remove bucket policies and configurations
            Write-Host "Removing bucket configurations..." -ForegroundColor Gray
            
            # Remove bucket policy (if any)
            aws s3api delete-bucket-policy --bucket $BucketName --region $Config.Region 2>$null
            
            # Remove bucket lifecycle (if any)
            aws s3api delete-bucket-lifecycle --bucket $BucketName --region $Config.Region 2>$null
            
            # Remove bucket cors (if any)
            aws s3api delete-bucket-cors --bucket $BucketName --region $Config.Region 2>$null
            
            # Remove bucket website (if any)
            aws s3api delete-bucket-website --bucket $BucketName --region $Config.Region 2>$null
            
            # Remove bucket notification (if any)
            $EmptyNotification = '{"TopicConfigurations":[],"QueueConfigurations":[],"LambdaConfigurations":[]}'
            $EmptyNotification | Out-File -FilePath "temp-empty-notification.json" -Encoding UTF8 -NoNewline
            aws s3api put-bucket-notification-configuration --bucket $BucketName --notification-configuration file://temp-empty-notification.json --region $Config.Region 2>$null
            Remove-Item "temp-empty-notification.json" -ErrorAction SilentlyContinue
            
            Write-Host "    [+] Bucket configurations removed" -ForegroundColor Green
            
            # Step 3: Wait a moment for eventual consistency
            Write-Host "Waiting for AWS eventual consistency..." -ForegroundColor Gray
            Start-Sleep -Seconds 10

            # Step 4: Delete the bucket with retry logic
            Write-Host "Deleting S3 bucket: $BucketName" -ForegroundColor Yellow
            $MaxRetries = 3
            $BucketDeleted = $false

            for ($Retry = 1; $Retry -le $MaxRetries; $Retry++) {
                aws s3api delete-bucket --bucket $BucketName --region $Config.Region 2>$null

                if ($LASTEXITCODE -eq 0) {
                    Write-Host "[+] S3 bucket deleted successfully: $BucketName" -ForegroundColor Green
                    $BucketDeleted = $true
                    break
                } else {
                    if ($Retry -lt $MaxRetries) {
                        Write-Host "    Attempt $Retry/$MaxRetries failed, retrying in 10 seconds..." -ForegroundColor Yellow
                        Start-Sleep -Seconds 10

                        # Check if bucket still has objects
                        $ObjectCount = aws s3 ls "s3://$BucketName" --recursive --summarize --region $Config.Region 2>$null | Select-String "Total Objects:"
                        if ($ObjectCount) {
                            Write-Host "    Bucket still contains objects, attempting to remove..." -ForegroundColor Yellow
                            aws s3 rm "s3://$BucketName" --recursive --region $Config.Region 2>$null
                        }
                    }
                }
            }

            if (-not $BucketDeleted) {
                Write-Host "[-] Failed to delete S3 bucket after $MaxRetries attempts: $BucketName" -ForegroundColor Red
                Write-Host "    This may be due to:" -ForegroundColor Yellow
                Write-Host "      - Bucket not empty (some objects may remain)" -ForegroundColor Yellow
                Write-Host "      - AWS eventual consistency delays" -ForegroundColor Yellow
                Write-Host "      - Bucket policies preventing deletion" -ForegroundColor Yellow
                Write-Host ""
                Write-Host "    Checking remaining objects..." -ForegroundColor Yellow
                aws s3 ls "s3://$BucketName" --recursive --region $Config.Region 2>$null | Select-Object -First 10
                Write-Host ""
                Write-Host "    Manual cleanup via AWS Console may be required" -ForegroundColor Yellow
            }
        }
    } else {
        Write-Host "[i] S3 bucket not found (already deleted or never created)" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 2: Remove EC2 Key Pair" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

if ($DryRun) {
    Write-Host "[DRY RUN] Would check for key pair: $($Config.KeyPairName)" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would delete key pair if found" -ForegroundColor Cyan
} else {
    Write-Host "Checking for EC2 key pair: $($Config.KeyPairName)" -ForegroundColor Yellow
    $KeyPairExists = aws ec2 describe-key-pairs --key-names $Config.KeyPairName --region $Config.Region 2>$null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Host "Key pair exists, deleting..." -ForegroundColor Yellow
        aws ec2 delete-key-pair --key-name $Config.KeyPairName --region $Config.Region
        
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[+] EC2 key pair deleted successfully" -ForegroundColor Green
        } else {
            Write-Host "[-] Failed to delete EC2 key pair" -ForegroundColor Red
        }
    } else {
        Write-Host "[i] Key pair not found (already deleted or never created)" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 3: Remove Local PEM Files" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

$PemFiles = Get-ChildItem -Path "keys" -Name "*$($Config.KeyPairName)*" -Include "*.pem" -ErrorAction SilentlyContinue

if ($PemFiles) {
    Write-Host "Found PEM files:" -ForegroundColor Yellow
    $PemFiles | ForEach-Object { Write-Host "  - $_" -ForegroundColor White }
    Write-Host ""
    
    if ($DryRun) {
        foreach ($PemFile in $PemFiles) {
            Write-Host "[DRY RUN] Would delete: keys\$PemFile" -ForegroundColor Cyan
        }
    } else {
        foreach ($PemFile in $PemFiles) {
            try {
                Remove-Item "keys\$PemFile" -Force
                Write-Host "[+] Deleted: keys\$PemFile" -ForegroundColor Green
            } catch {
                Write-Host "[-] Failed to delete: keys\$PemFile - $_" -ForegroundColor Red
            }
        }
    }
} else {
    Write-Host "[i] No PEM files found for key pair: $($Config.KeyPairName)" -ForegroundColor Gray
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 4: Remove IAM User" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

if ($DryRun) {
    Write-Host "[DRY RUN] Would check for IAM user: $Username" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would detach policies and delete access keys" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would delete IAM user if found" -ForegroundColor Cyan
} else {
    Write-Host "Checking for IAM user: $Username" -ForegroundColor Yellow
    $UserExists = aws iam get-user --user-name $Username 2>$null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Host "IAM user exists, proceeding with cleanup..." -ForegroundColor Yellow
        
        # Detach policies from user
        Write-Host "Detaching policies from user..." -ForegroundColor Yellow
        $AttachedPolicies = aws iam list-attached-user-policies --user-name $Username --query "AttachedPolicies[].PolicyArn" --output text 2>$null
        
        if ($AttachedPolicies) {
            $AttachedPolicies -split "`t" | ForEach-Object {
                $PolicyArn = $_.Trim()
                if ($PolicyArn) {
                    Write-Host "  Detaching policy: $PolicyArn" -ForegroundColor Gray
                    aws iam detach-user-policy --user-name $Username --policy-arn $PolicyArn
                }
            }
        }
        
        # Delete access keys
        Write-Host "Deleting access keys for user..." -ForegroundColor Yellow
        $AccessKeys = aws iam list-access-keys --user-name $Username --query "AccessKeyMetadata[].AccessKeyId" --output text 2>$null
        
        if ($AccessKeys) {
            $AccessKeys -split "`t" | ForEach-Object {
                $AccessKeyId = $_.Trim()
                if ($AccessKeyId) {
                    Write-Host "  Deleting access key: $AccessKeyId" -ForegroundColor Gray
                    aws iam delete-access-key --user-name $Username --access-key-id $AccessKeyId
                }
            }
        }
        
        # Delete user
        Write-Host "Deleting IAM user: $Username" -ForegroundColor Yellow
        aws iam delete-user --user-name $Username
        
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[+] IAM user deleted successfully" -ForegroundColor Green
        } else {
            Write-Host "[-] Failed to delete IAM user" -ForegroundColor Red
        }
    } else {
        Write-Host "[i] IAM user not found (already deleted or never created)" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 5: Remove IAM Policy" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

$PolicyArn = "arn:aws:iam::${AccountId}:policy/$($Config.PolicyName)"

if ($DryRun) {
    Write-Host "[DRY RUN] Would check for IAM policy: $($Config.PolicyName)" -ForegroundColor Cyan
    Write-Host "[DRY RUN] Would delete policy if found: $PolicyArn" -ForegroundColor Cyan
} else {
    Write-Host "Checking for IAM policy: $($Config.PolicyName)" -ForegroundColor Yellow
    $PolicyExists = aws iam get-policy --policy-arn $PolicyArn 2>$null
    
    if ($LASTEXITCODE -eq 0) {
        Write-Host "IAM policy exists, deleting..." -ForegroundColor Yellow
        aws iam delete-policy --policy-arn $PolicyArn
        
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[+] IAM policy deleted successfully" -ForegroundColor Green
        } else {
            Write-Host "[-] Failed to delete IAM policy (may still be attached)" -ForegroundColor Red
        }
    } else {
        Write-Host "[i] IAM policy not found (already deleted or never created)" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Red
Write-Host "STEP 6: Clean Up Local Files" -ForegroundColor Red
Write-Host "====================================================" -ForegroundColor Red

$LocalFiles = @(
    "temp\user-credentials.json",
    "ambari-emr-policy.json"
)

foreach ($LocalFile in $LocalFiles) {
    if (Test-Path $LocalFile) {
        if ($DryRun) {
            Write-Host "[DRY RUN] Would delete: $LocalFile" -ForegroundColor Cyan
        } else {
            try {
                Remove-Item $LocalFile -Force
                Write-Host "[+] Deleted: $LocalFile" -ForegroundColor Green
            } catch {
                Write-Host "[-] Failed to delete: $LocalFile - $_" -ForegroundColor Red
            }
        }
    } else {
        Write-Host "[i] File not found: $LocalFile" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Green
Write-Host "SETUP CLEANUP COMPLETE" -ForegroundColor Green
Write-Host "====================================================" -ForegroundColor Green
Write-Host ""

if ($DryRun) {
    Write-Host "DRY RUN SUMMARY - No actual changes were made" -ForegroundColor Cyan
    Write-Host "To perform actual cleanup, run without -DryRun flag" -ForegroundColor Cyan
} else {
    Write-Host "CLEANUP SUMMARY:" -ForegroundColor Green
    Write-Host "[+] S3 Bucket: $($Config.S3BucketName)" -ForegroundColor White
    Write-Host "[+] EC2 Key Pair: $($Config.KeyPairName)" -ForegroundColor White
    Write-Host "[+] Local PEM Files" -ForegroundColor White
    Write-Host "[+] IAM User: $Username" -ForegroundColor White
    Write-Host "[+] IAM Policy: $($Config.PolicyName)" -ForegroundColor White
    Write-Host "[+] Local Setup Files" -ForegroundColor White
    Write-Host ""
    Write-Host "All setup resources for $($Config.Environment) environment have been removed." -ForegroundColor Green
    Write-Host "You can now run setup.ps1 again for a fresh start." -ForegroundColor Green
}

Write-Host ""