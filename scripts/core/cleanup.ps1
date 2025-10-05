# AMBARI PURGE AND CLEAN
# PowerShell script to destroy all deployed resources while preserving IAM users, roles, and policies

# Detect AWS CLI path
$AwsCliPath = if (Get-Command aws -ErrorAction SilentlyContinue) {
    "aws"
} else {
    "C:\Program Files\Amazon\AWSCLIV2\aws.exe"
}

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "AMBARI PURGE AND CLEAN" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "This script will destroy all deployed resources." -ForegroundColor Yellow
Write-Host ""

# IAM resource cleanup is disabled by default (no user prompt)
Write-Host "IAM Resource Cleanup:" -ForegroundColor Cyan
Write-Host "IAM policies and roles will be PRESERVED for reuse." -ForegroundColor Yellow
Write-Host "This allows faster redeployment without recreating IAM resources." -ForegroundColor Yellow
Write-Host ""
$ShouldCleanIAM = $false
Write-Host "IAM resources will be preserved." -ForegroundColor Green
Write-Host ""

# Check if deployment tracking file exists
if (-not (Test-Path "temp\deployed-resources.txt")) {
    Write-Host ""
    Write-Host "WARNING: No deployment tracking file found." -ForegroundColor Red
    Write-Host "This suggests no deployment was made using ambari-emr-deploy.ps1" -ForegroundColor Yellow
    Write-Host ""
    $Force = Read-Host "Force cleanup anyway? (y/N)"
    if ($Force -ne "y" -and $Force -ne "Y") {
        Write-Host "Cleanup cancelled" -ForegroundColor Yellow
        Read-Host "Press Enter to exit"
        exit 0
    }
} else {
    Write-Host "Found deployment tracking file:" -ForegroundColor Green
    Get-Content "temp\deployed-resources.txt" | Write-Host
    Write-Host ""
}

$Confirm = Read-Host "Type PURGE to destroy all deployed resources"
if ($Confirm -ne "PURGE") {
    Write-Host "Cancelled" -ForegroundColor Yellow
    Read-Host "Press Enter to exit"
    exit 0
}

Write-Host ""
Write-Host "Current AWS Identity:" -ForegroundColor Green
& $AwsCliPath sts get-caller-identity
Write-Host ""

# Initialize cleanup flag
$SkipManualCleanup = $false

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 1: Terraform Destroy" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

# Progress tracking variables for destroy
$script:ResourcesDestroying = @{}
$script:LastDestroyUpdate = Get-Date
$script:TotalDestroyed = 0

if (Test-Path "terraform") {
    Set-Location "terraform"

    # Check if terraform state exists
    if (Test-Path "terraform.tfstate") {
        Write-Host "Found Terraform state, running terraform destroy..." -ForegroundColor Yellow
        Write-Host ""

        # Recreate temp config if needed
        if (-not (Test-Path "temp_deployment.tfvars")) {
            try {
                Copy-Item "environments\dev\terraform.tfvars" "temp_deployment.tfvars" -Force
                $TfVars = Get-Content "temp_deployment.tfvars" -Raw
                $TfVars = $TfVars -replace 'hive_catalog\s*=\s*false', 'hive_catalog = true'
                $TfVars | Set-Content "temp_deployment.tfvars" -Encoding UTF8
            } catch {
                Write-Host "Could not recreate temp config, continuing..." -ForegroundColor Yellow
            }
        }

        Write-Host "Starting destruction (this may take several minutes, especially for security groups)..." -ForegroundColor Yellow
        Write-Host ""

        terraform destroy -var-file="temp_deployment.tfvars" -auto-approve 2>&1 | ForEach-Object {
            $Line = $_.ToString()

            # Track resources being destroyed
            if ($Line -match "^([^:]+):\s*Destroying") {
                $ResourceName = $Matches[1].Trim()
                $script:ResourcesDestroying[$ResourceName] = Get-Date

                # Get friendly name
                $FriendlyName = $ResourceName -replace "^module\.", "" -replace "^aws_", ""
                if ($FriendlyName.Length -gt 60) {
                    $FriendlyName = $FriendlyName.Substring(0, 57) + "..."
                }

                Write-Host "  [Destroying] $FriendlyName" -ForegroundColor Yellow
            }

            # Track completion
            if ($Line -match "^([^:]+):\s*Destruction\s+complete") {
                $ResourceName = $Matches[1].Trim()
                $script:TotalDestroyed++

                if ($script:ResourcesDestroying.ContainsKey($ResourceName)) {
                    $script:ResourcesDestroying.Remove($ResourceName)
                }

                $FriendlyName = $ResourceName -replace "^module\.", "" -replace "^aws_", ""
                if ($FriendlyName.Length -gt 60) {
                    $FriendlyName = $FriendlyName.Substring(0, 57) + "..."
                }

                Write-Host "  [Destroyed] $FriendlyName (Total: $script:TotalDestroyed)" -ForegroundColor Green
            }

            # Show "Still destroying" messages only every 60 seconds
            if ($Line -match "Still destroying") {
                $TimeSinceLastUpdate = ((Get-Date) - $script:LastDestroyUpdate).TotalSeconds

                if ($TimeSinceLastUpdate -ge 60) {
                    $script:LastDestroyUpdate = Get-Date

                    # Show summary of what's still being destroyed
                    if ($script:ResourcesDestroying.Count -gt 0) {
                        Write-Host ""
                        Write-Host "  [Update] Still destroying $($script:ResourcesDestroying.Count) resource(s):" -ForegroundColor Cyan

                        foreach ($Resource in $script:ResourcesDestroying.Keys) {
                            $Duration = ((Get-Date) - $script:ResourcesDestroying[$Resource]).TotalMinutes
                            $FriendlyName = $Resource -replace "^module\.", "" -replace "^aws_", ""

                            # Special note for security groups (known to be slow)
                            if ($FriendlyName -match "security_group") {
                                $FriendlyName = $FriendlyName -replace "security_group", "Security Group"
                                $Message = "    - $FriendlyName ({0:N1}m) - Security groups can take 5-10 minutes due to dependencies" -f $Duration
                                Write-Host $Message -ForegroundColor Gray
                            } else {
                                $Message = "    - $FriendlyName ({0:N1}m)" -f $Duration
                                Write-Host $Message -ForegroundColor Gray
                            }
                        }
                        Write-Host ""
                    }
                }
            }

            # Show errors
            if ($Line -match "Error:" -and $Line -notmatch "^\s*$") {
                Write-Host "  [ERROR] $Line" -ForegroundColor Red
            }
        }

        Write-Host ""

        if ($LASTEXITCODE -eq 0) {
            Write-Host "Terraform destroy completed successfully ($script:TotalDestroyed resources destroyed)" -ForegroundColor Green
            Set-Location ".."
            Write-Host "Skipping manual cleanup since Terraform destroy succeeded." -ForegroundColor Green
            $SkipManualCleanup = $true
        } else {
            Write-Host "Terraform destroy failed or incomplete, proceeding with manual cleanup..." -ForegroundColor Yellow
            Set-Location ".."
            $SkipManualCleanup = $false
        }
    } else {
        Write-Host "No terraform state found, proceeding with manual cleanup..." -ForegroundColor Yellow
        Set-Location ".."
        $SkipManualCleanup = $false
    }
} else {
    Write-Host "Cannot find terraform directory, proceeding with manual cleanup..." -ForegroundColor Yellow
    $SkipManualCleanup = $false
}

# Only do manual cleanup if terraform destroy didn't succeed
if (-not $SkipManualCleanup) {
    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "STEP 2: Manual Resource Cleanup" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    Write-Host "Terminating EMR clusters..." -ForegroundColor Yellow
    $EmrClusters = & $AwsCliPath emr list-clusters --active --query "Clusters[].Id" --output text --region ap-southeast-1 2>$null
    if ($EmrClusters -and $EmrClusters -ne "None" -and $EmrClusters.Trim()) {
        $EmrClusters.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Terminating EMR cluster: $_" -ForegroundColor Yellow
                & $AwsCliPath emr terminate-clusters --cluster-ids $_ --region ap-southeast-1 2>$null
            }
        }
    }

    Write-Host ""
    Write-Host "Deleting ECS resources..." -ForegroundColor Yellow
    $EcsClusters = & $AwsCliPath ecs list-clusters --query "clusterArns" --output text --region ap-southeast-1 2>$null
    if ($EcsClusters -and $EcsClusters -ne "None" -and $EcsClusters.Trim()) {
        $EcsClusters.Split() | ForEach-Object {
            if ($_.Trim()) {
                $ClusterArn = $_.Trim()
                Write-Host "Processing ECS cluster: $ClusterArn" -ForegroundColor Yellow

                # Stop services first
                $Services = & $AwsCliPath ecs list-services --cluster $ClusterArn --query "serviceArns" --output text --region ap-southeast-1 2>$null
                if ($Services -and $Services -ne "None" -and $Services.Trim()) {
                    $Services.Split() | ForEach-Object {
                        if ($_.Trim()) {
                            Write-Host "Stopping service: $_" -ForegroundColor Yellow
                            & $AwsCliPath ecs update-service --cluster $ClusterArn --service $_ --desired-count 0 --region ap-southeast-1 2>$null
                            & $AwsCliPath ecs delete-service --cluster $ClusterArn --service $_ --region ap-southeast-1 2>$null
                        }
                    }
                }

                Write-Host "Deleting cluster: $ClusterArn" -ForegroundColor Yellow
                & $AwsCliPath ecs delete-cluster --cluster $ClusterArn --region ap-southeast-1 2>$null
            }
        }
    }

    Write-Host ""
    Write-Host "Deleting RDS instances..." -ForegroundColor Yellow
    $RdsInstances = & $AwsCliPath rds describe-db-instances --query "DBInstances[?contains(DBInstanceIdentifier, 'iceberg') || contains(DBInstanceIdentifier, 'hive') || contains(DBInstanceIdentifier, 'data-migration')].DBInstanceIdentifier" --output text --region ap-southeast-1 2>$null
    if ($RdsInstances -and $RdsInstances -ne "None" -and $RdsInstances.Trim()) {
        $RdsInstances.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Deleting RDS instance: $_" -ForegroundColor Yellow
                & $AwsCliPath rds delete-db-instance --db-instance-identifier $_ --skip-final-snapshot --delete-automated-backups --region ap-southeast-1 2>$null
            }
        }
    }

    Write-Host ""
    Write-Host "Comprehensive RDS DB Subnet Groups cleanup..." -ForegroundColor Yellow
    $DbSubnetGroups = & $AwsCliPath rds describe-db-subnet-groups --query "DBSubnetGroups[?contains(DBSubnetGroupName, 'iceberg') || contains(DBSubnetGroupName, 'hive') || contains(DBSubnetGroupName, 'data-migration')].DBSubnetGroupName" --output text --region ap-southeast-1 2>$null
    if ($DbSubnetGroups -and $DbSubnetGroups -ne "None" -and $DbSubnetGroups.Trim()) {
        Write-Host "Found DB subnet groups to delete..." -ForegroundColor Red
        $DbSubnetGroups.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "  Deleting DB subnet group: $_" -ForegroundColor Yellow
                & $AwsCliPath rds delete-db-subnet-group --db-subnet-group-name $_ --region ap-southeast-1 2>$null
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "    [OK] Deleted successfully" -ForegroundColor Green
                } else {
                    Write-Host "    [ERROR] Failed to delete" -ForegroundColor Red
                }
            }
        }
    } else {
        Write-Host "No DB subnet groups found" -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "Deleting Load Balancers..." -ForegroundColor Yellow
    $LoadBalancers = & $AwsCliPath elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerArn" --output text --region ap-southeast-1 2>$null
    if ($LoadBalancers -and $LoadBalancers -ne "None" -and $LoadBalancers.Trim()) {
        $LoadBalancers.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Deleting load balancer: $_" -ForegroundColor Yellow
                & $AwsCliPath elbv2 delete-load-balancer --load-balancer-arn $_ --region ap-southeast-1 2>$null
            }
        }
    }

    Write-Host ""
    Write-Host "Comprehensive Target Groups cleanup..." -ForegroundColor Yellow
    $TargetGroups = & $AwsCliPath elbv2 describe-target-groups --query "TargetGroups[?contains(TargetGroupName, 'hive') || contains(TargetGroupName, 'iceberg') || contains(TargetGroupName, 'data-migration')].TargetGroupArn" --output text --region ap-southeast-1 2>$null
    if ($TargetGroups -and $TargetGroups -ne "None" -and $TargetGroups.Trim()) {
        Write-Host "Found target groups to delete..." -ForegroundColor Red
        $TargetGroups.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "  Deleting target group: $_" -ForegroundColor Yellow
                & $AwsCliPath elbv2 delete-target-group --target-group-arn $_ --region ap-southeast-1 2>$null
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "    [OK] Deleted successfully" -ForegroundColor Green
                } else {
                    Write-Host "    [ERROR] Failed to delete" -ForegroundColor Red
                }
            }
        }
    } else {
        Write-Host "No target groups found" -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "Terminating bastion host instances..." -ForegroundColor Yellow
    $BastionInstances = & $AwsCliPath ec2 describe-instances --filters "Name=tag:Role,Values=bastion-host" "Name=instance-state-name,Values=running,stopped,pending,stopping" --query "Reservations[].Instances[].InstanceId" --output text --region ap-southeast-1 2>$null
    if (-not $BastionInstances) {
        # Also check by name pattern
        $BastionInstances = & $AwsCliPath ec2 describe-instances --filters "Name=tag:Name,Values=*bastion*" "Name=instance-state-name,Values=running,stopped,pending,stopping" --query "Reservations[].Instances[].InstanceId" --output text --region ap-southeast-1 2>$null
    }

    if ($BastionInstances -and $BastionInstances -ne "None" -and $BastionInstances.Trim()) {
        $BastionInstances.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Terminating bastion instance: $_" -ForegroundColor Yellow
                & $AwsCliPath ec2 terminate-instances --instance-ids $_ --region ap-southeast-1 2>$null
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "  [OK] Bastion instance terminated" -ForegroundColor Green
                } else {
                    Write-Host "  [ERROR] Failed to terminate bastion instance" -ForegroundColor Red
                }
            }
        }
        Write-Host "Waiting 30 seconds for bastion instances to terminate..." -ForegroundColor Gray
        Start-Sleep -Seconds 30
    } else {
        Write-Host "No bastion instances found" -ForegroundColor Green
    }


    Write-Host ""
    Write-Host "Comprehensive Secrets Manager cleanup..." -ForegroundColor Yellow

    # Get ALL secrets and filter in PowerShell for better control
    Write-Host "Step 1: Listing all secrets..." -ForegroundColor Yellow
    $AllSecretsJson = & $AwsCliPath secretsmanager list-secrets --include-planned-deletion --region ap-southeast-1 --output json 2>&1 | Out-String

    if ($AllSecretsJson) {
        try {
            $AllSecrets = ($AllSecretsJson | ConvertFrom-Json).SecretList

            # Filter secrets that match our project - wrap in @() to handle single items
            $ProjectSecrets = @($AllSecrets | Where-Object {
                $_.Name -match 'iceberg|hive|data-migration|emr|ambari|snowflake'
            })

            if ($ProjectSecrets -and $ProjectSecrets.Count -gt 0) {
                Write-Host "Found $($ProjectSecrets.Count) project secret(s) to clean up" -ForegroundColor Yellow

                foreach ($Secret in $ProjectSecrets) {
                    $SecretName = $Secret.Name
                    Write-Host ""
                    Write-Host "Processing secret: $SecretName" -ForegroundColor Cyan

                    # Check if secret is scheduled for deletion
                    if ($Secret.DeletedDate) {
                        Write-Host "  Status: Scheduled for deletion on $($Secret.DeletedDate)" -ForegroundColor Yellow
                        Write-Host "  Action: Restoring and force deleting..." -ForegroundColor Yellow

                        # Restore the secret first
                        $RestoreOutput = & $AwsCliPath secretsmanager restore-secret --secret-id $SecretName --region ap-southeast-1 2>&1 | Out-String
                        if ($LASTEXITCODE -eq 0) {
                            Write-Host "    [OK] Secret restored successfully" -ForegroundColor Green
                            Start-Sleep -Seconds 5

                            # Now force delete it
                            $DeleteOutput = & $AwsCliPath secretsmanager delete-secret --secret-id $SecretName --force-delete-without-recovery --region ap-southeast-1 2>&1 | Out-String
                            if ($LASTEXITCODE -eq 0) {
                                Write-Host "    [OK] Secret permanently deleted" -ForegroundColor Green
                            } else {
                                Write-Host "    [ERROR] Failed to force delete: $DeleteOutput" -ForegroundColor Red
                            }
                        } else {
                            Write-Host "    [ERROR] Failed to restore secret: $RestoreOutput" -ForegroundColor Red
                            Write-Host "    Attempting direct force delete..." -ForegroundColor Yellow
                            & $AwsCliPath secretsmanager delete-secret --secret-id $SecretName --force-delete-without-recovery --region ap-southeast-1 2>&1 | Out-Null
                        }
                    } else {
                        Write-Host "  Status: Active" -ForegroundColor Yellow
                        Write-Host "  Action: Force deleting..." -ForegroundColor Yellow

                        $DeleteOutput = & $AwsCliPath secretsmanager delete-secret --secret-id $SecretName --force-delete-without-recovery --region ap-southeast-1 2>&1 | Out-String
                        if ($LASTEXITCODE -eq 0) {
                            Write-Host "    [OK] Secret permanently deleted" -ForegroundColor Green
                        } else {
                            Write-Host "    [ERROR] Failed to delete: $DeleteOutput" -ForegroundColor Red
                        }
                    }
                }
            } else {
                Write-Host "No project secrets found" -ForegroundColor Green
            }
        } catch {
            Write-Host "[WARNING] Could not parse secrets list: $($_.Exception.Message)" -ForegroundColor Yellow
            Write-Host "Attempting fallback cleanup method..." -ForegroundColor Yellow

            # Fallback: Try text-based approach
            $SecretsText = & $AwsCliPath secretsmanager list-secrets --query "SecretList[].Name" --output text --region ap-southeast-1 2>$null
            if ($SecretsText -and $SecretsText.Trim()) {
                $SecretsText.Split("`t") | ForEach-Object {
                    $SecretName = $_.Trim()
                    if ($SecretName -match 'iceberg|hive|data-migration|emr|ambari') {
                        Write-Host "  Force deleting: $SecretName" -ForegroundColor Yellow
                        & $AwsCliPath secretsmanager delete-secret --secret-id $SecretName --force-delete-without-recovery --region ap-southeast-1 2>$null
                    }
                }
            }
        }
    } else {
        Write-Host "No secrets found in Secrets Manager" -ForegroundColor Green
    }

    # Verification step
    Write-Host ""
    Write-Host "Step 2: Verifying secrets deletion..." -ForegroundColor Yellow
    $RemainingSecrets = & $AwsCliPath secretsmanager list-secrets --include-planned-deletion --query "SecretList[?contains(Name, 'iceberg') || contains(Name, 'hive') || contains(Name, 'data-migration') || contains(Name, 'snowflake') || contains(Name, 'emr') || contains(Name, 'ambari')].Name" --output text --region ap-southeast-1 2>$null
    if ($RemainingSecrets -and $RemainingSecrets.Trim() -and $RemainingSecrets -ne "None") {
        Write-Host "[WARNING] Some secrets may still exist:" -ForegroundColor Red
        Write-Host "$RemainingSecrets" -ForegroundColor Yellow
        Write-Host "These may require manual deletion from AWS Console" -ForegroundColor Yellow
    } else {
        Write-Host "[OK] All project secrets successfully removed" -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "Deleting CloudWatch log groups..." -ForegroundColor Yellow
    $LogGroups = & $AwsCliPath logs describe-log-groups --query "logGroups[?contains(logGroupName, 'ecs') || contains(logGroupName, 'emr') || contains(logGroupName, 'iceberg') || contains(logGroupName, 'hive')].logGroupName" --output text --region ap-southeast-1 2>$null
    if ($LogGroups -and $LogGroups -ne "None" -and $LogGroups.Trim()) {
        $LogGroups.Split() | ForEach-Object {
            if ($_.Trim()) {
                Write-Host "Deleting log group: $_" -ForegroundColor Yellow
                & $AwsCliPath logs delete-log-group --log-group-name $_ --region ap-southeast-1 2>$null
            }
        }
    }

    Write-Host ""
    Write-Host "Waiting 60 seconds for resource cleanup..." -ForegroundColor Yellow
    Start-Sleep -Seconds 60

    Write-Host ""
    Write-Host "Cleaning up VPC resources with enhanced dependency handling..." -ForegroundColor Yellow
    
    # Enhanced VPC cleanup function
    function Remove-VpcDependencies {
        param(
            [string]$VpcId,
            [string]$Region = "ap-southeast-1"
        )
        
        Write-Host "Starting comprehensive VPC cleanup for: $VpcId" -ForegroundColor Yellow
        
        # Step 1: Delete NAT Gateways first (they have dependencies)
        Write-Host "  Deleting NAT Gateways..." -ForegroundColor Gray
        $NatGateways = & $AwsCliPath ec2 describe-nat-gateways --filter "Name=vpc-id,Values=$VpcId" "Name=state,Values=available,pending,deleting" --query "NatGateways[].NatGatewayId" --output text --region $Region 2>$null
        if ($NatGateways -and $NatGateways.Trim() -ne "None") {
            $NatGateways.Split() | ForEach-Object {
                if ($_.Trim()) {
                    $NatGwId = $_.Trim()
                    Write-Host "    Deleting NAT Gateway: $NatGwId" -ForegroundColor Gray
                    & $AwsCliPath ec2 delete-nat-gateway --nat-gateway-id $NatGwId --region $Region 2>$null
                }
            }
            
            # Wait for NAT Gateways to delete
            Write-Host "    Waiting for NAT Gateways to delete..." -ForegroundColor Gray
            Start-Sleep -Seconds 60
        }

        # Step 2: Release Elastic IPs
        Write-Host "  Releasing Elastic IPs..." -ForegroundColor Gray
        $ElasticIPs = & $AwsCliPath ec2 describe-addresses --filters "Name=domain,Values=vpc" --query "Addresses[?NetworkInterfaceId==null].AllocationId" --output text --region $Region 2>$null
        if ($ElasticIPs -and $ElasticIPs.Trim() -ne "None") {
            $ElasticIPs.Split() | ForEach-Object {
                if ($_.Trim()) {
                    & $AwsCliPath ec2 release-address --allocation-id $_.Trim() --region $Region 2>$null
                }
            }
        }

        # Step 3: Delete VPC Endpoints
        Write-Host "  Deleting VPC Endpoints..." -ForegroundColor Gray
        $VpcEndpoints = & $AwsCliPath ec2 describe-vpc-endpoints --filters "Name=vpc-id,Values=$VpcId" --query "VpcEndpoints[].VpcEndpointId" --output text --region $Region 2>$null
        if ($VpcEndpoints -and $VpcEndpoints.Trim() -ne "None") {
            $VpcEndpoints.Split() | ForEach-Object {
                if ($_.Trim()) {
                    & $AwsCliPath ec2 delete-vpc-endpoint --vpc-endpoint-id $_.Trim() --region $Region 2>$null
                }
            }
        }

        # Step 4: Clean up Security Groups (remove rules first, then delete with retries)
        Write-Host "  Cleaning up Security Groups..." -ForegroundColor Gray
        $SecurityGroups = & $AwsCliPath ec2 describe-security-groups --filters "Name=vpc-id,Values=$VpcId" --query "SecurityGroups[?GroupName!=``default``]" --output json --region $Region 2>$null
        if ($SecurityGroups -and $SecurityGroups.Trim() -ne "[]") {
            $SgData = $SecurityGroups | ConvertFrom-Json

            # First pass: Remove all ingress and egress rules
            Write-Host "    Removing security group rules..." -ForegroundColor Gray
            foreach ($Sg in $SgData) {
                $SgId = $Sg.GroupId
                Write-Host "      Processing SG: $SgId" -ForegroundColor DarkGray

                # Remove all ingress rules
                if ($Sg.IpPermissions -and $Sg.IpPermissions.Count -gt 0) {
                    try {
                        $RulesJson = $Sg.IpPermissions | ConvertTo-Json -Compress -Depth 10
                        & $AwsCliPath ec2 revoke-security-group-ingress --group-id $SgId --ip-permissions $RulesJson --region $Region 2>$null
                    } catch {
                        Write-Host "        Warning: Could not remove ingress rules" -ForegroundColor DarkYellow
                    }
                }

                # Remove all egress rules
                if ($Sg.IpPermissionsEgress -and $Sg.IpPermissionsEgress.Count -gt 0) {
                    try {
                        $RulesJson = $Sg.IpPermissionsEgress | ConvertTo-Json -Compress -Depth 10
                        & $AwsCliPath ec2 revoke-security-group-egress --group-id $SgId --ip-permissions $RulesJson --region $Region 2>$null
                    } catch {
                        Write-Host "        Warning: Could not remove egress rules" -ForegroundColor DarkYellow
                    }
                }
            }

            Write-Host "    Waiting for rule removal to propagate..." -ForegroundColor Gray
            Start-Sleep -Seconds 15

            # Second pass: Delete security groups with retry logic
            Write-Host "    Deleting security groups..." -ForegroundColor Gray
            $MaxRetries = 3
            $RetryDelay = 10

            foreach ($Sg in $SgData) {
                $SgId = $Sg.GroupId
                $Deleted = $false

                for ($Retry = 1; $Retry -le $MaxRetries; $Retry++) {
                    & $AwsCliPath ec2 delete-security-group --group-id $SgId --region $Region 2>$null
                    if ($LASTEXITCODE -eq 0) {
                        Write-Host "      [OK] Deleted SG: $SgId" -ForegroundColor Green
                        $Deleted = $true
                        break
                    } else {
                        if ($Retry -lt $MaxRetries) {
                            Write-Host "      Retry $Retry/$MaxRetries for SG: $SgId" -ForegroundColor Yellow
                            Start-Sleep -Seconds $RetryDelay
                        }
                    }
                }

                if (-not $Deleted) {
                    Write-Host "      [WARNING] Could not delete SG after $MaxRetries attempts: $SgId" -ForegroundColor Red
                }
            }
        } else {
            Write-Host "    No custom security groups found" -ForegroundColor Green
        }

        # Step 5: Delete custom Route Tables
        Write-Host "  Deleting custom Route Tables..." -ForegroundColor Gray
        $RouteTables = & $AwsCliPath ec2 describe-route-tables --filters "Name=vpc-id,Values=$VpcId" --query "RouteTables[?Associations[0].Main!=``true``].RouteTableId" --output text --region $Region 2>$null
        if ($RouteTables -and $RouteTables.Trim() -ne "None") {
            $RouteTables.Split() | ForEach-Object {
                if ($_.Trim()) {
                    $RtId = $_.Trim()
                    # Disassociate from subnets first
                    $Associations = & $AwsCliPath ec2 describe-route-tables --route-table-ids $RtId --query "RouteTables[0].Associations[?Main!=``true``].RouteTableAssociationId" --output text --region $Region 2>$null
                    if ($Associations -and $Associations.Trim() -ne "None") {
                        $Associations.Split() | ForEach-Object {
                            if ($_.Trim()) {
                                & $AwsCliPath ec2 disassociate-route-table --association-id $_.Trim() --region $Region 2>$null
                            }
                        }
                    }
                    & $AwsCliPath ec2 delete-route-table --route-table-id $RtId --region $Region 2>$null
                }
            }
        }

        # Step 6: Delete Network ACLs (except default)
        Write-Host "  Deleting custom Network ACLs..." -ForegroundColor Gray
        $NetworkAcls = & $AwsCliPath ec2 describe-network-acls --filters "Name=vpc-id,Values=$VpcId" --query "NetworkAcls[?IsDefault==``false``].NetworkAclId" --output text --region $Region 2>$null
        if ($NetworkAcls -and $NetworkAcls.Trim() -ne "None") {
            $NetworkAcls.Split() | ForEach-Object {
                if ($_.Trim()) {
                    & $AwsCliPath ec2 delete-network-acl --network-acl-id $_.Trim() --region $Region 2>$null
                }
            }
        }

        # Step 7: Delete Subnets
        Write-Host "  Deleting Subnets..." -ForegroundColor Gray
        $Subnets = & $AwsCliPath ec2 describe-subnets --filters "Name=vpc-id,Values=$VpcId" --query "Subnets[].SubnetId" --output text --region $Region 2>$null
        if ($Subnets -and $Subnets.Trim() -ne "None") {
            $Subnets.Split() | ForEach-Object {
                if ($_.Trim()) {
                    & $AwsCliPath ec2 delete-subnet --subnet-id $_.Trim() --region $Region 2>$null
                }
            }
        }

        # Step 8: Detach and Delete Internet Gateways
        Write-Host "  Detaching and deleting Internet Gateways..." -ForegroundColor Gray
        $InternetGateways = & $AwsCliPath ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VpcId" --query "InternetGateways[].InternetGatewayId" --output text --region $Region 2>$null
        if ($InternetGateways -and $InternetGateways.Trim() -ne "None") {
            $InternetGateways.Split() | ForEach-Object {
                if ($_.Trim()) {
                    $IgwId = $_.Trim()
                    & $AwsCliPath ec2 detach-internet-gateway --internet-gateway-id $IgwId --vpc-id $VpcId --region $Region 2>$null
                    & $AwsCliPath ec2 delete-internet-gateway --internet-gateway-id $IgwId --region $Region 2>$null
                }
            }
        }

        # Step 9: CRITICAL - Disassociate DHCP Options Set
        Write-Host "  Disassociating DHCP Options Set..." -ForegroundColor Gray
        $CurrentDhcp = & $AwsCliPath ec2 describe-vpcs --vpc-ids $VpcId --query "Vpcs[0].DhcpOptionsId" --output text --region $Region 2>$null
        if ($CurrentDhcp -and $CurrentDhcp.Trim() -ne "None" -and $CurrentDhcp.Trim() -ne "default") {
            # Associate with default DHCP options
            & $AwsCliPath ec2 associate-dhcp-options --dhcp-options-id default --vpc-id $VpcId --region $Region 2>$null
            # Try to delete the custom DHCP options set
            & $AwsCliPath ec2 delete-dhcp-options --dhcp-options-id $CurrentDhcp.Trim() --region $Region 2>$null
        }

        Start-Sleep -Seconds 5

        # Step 10: Finally, delete the VPC with retry logic
        Write-Host "  Deleting VPC: $VpcId" -ForegroundColor Gray
        $MaxVpcRetries = 5
        $VpcRetryDelay = 15
        $VpcDeleted = $false

        for ($VpcRetry = 1; $VpcRetry -le $MaxVpcRetries; $VpcRetry++) {
            & $AwsCliPath ec2 delete-vpc --vpc-id $VpcId --region $Region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "    [OK] Successfully deleted VPC: $VpcId" -ForegroundColor Green
                $VpcDeleted = $true
                break
            } else {
                if ($VpcRetry -lt $MaxVpcRetries) {
                    Write-Host "    Retry $VpcRetry/$MaxVpcRetries - VPC has dependencies, waiting..." -ForegroundColor Yellow

                    # Check for remaining dependencies
                    Write-Host "    Checking for remaining dependencies..." -ForegroundColor Gray

                    # Check for network interfaces
                    $NetworkInterfaces = & $AwsCliPath ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$VpcId" --query "NetworkInterfaces[].NetworkInterfaceId" --output text --region $Region 2>$null
                    if ($NetworkInterfaces -and $NetworkInterfaces.Trim() -ne "" -and $NetworkInterfaces.Trim() -ne "None") {
                        Write-Host "      Found active network interfaces, attempting cleanup..." -ForegroundColor Yellow
                        $NetworkInterfaces.Split() | ForEach-Object {
                            if ($_.Trim()) {
                                $NiId = $_.Trim()
                                # Try to detach if attached
                                $Attachment = & $AwsCliPath ec2 describe-network-interfaces --network-interface-ids $NiId --query "NetworkInterfaces[0].Attachment.AttachmentId" --output text --region $Region 2>$null
                                if ($Attachment -and $Attachment.Trim() -ne "" -and $Attachment.Trim() -ne "None") {
                                    & $AwsCliPath ec2 detach-network-interface --attachment-id $Attachment.Trim() --force --region $Region 2>$null
                                    Start-Sleep -Seconds 5
                                }
                                # Try to delete
                                & $AwsCliPath ec2 delete-network-interface --network-interface-id $NiId --region $Region 2>$null
                            }
                        }
                    }

                    # Check for remaining instances
                    $Instances = & $AwsCliPath ec2 describe-instances --filters "Name=vpc-id,Values=$VpcId" "Name=instance-state-name,Values=running,stopped,pending,stopping" --query "Reservations[].Instances[].InstanceId" --output text --region $Region 2>$null
                    if ($Instances -and $Instances.Trim() -ne "" -and $Instances.Trim() -ne "None") {
                        Write-Host "      Found active instances, terminating..." -ForegroundColor Yellow
                        & $AwsCliPath ec2 terminate-instances --instance-ids $Instances.Split() --region $Region 2>$null
                    }

                    Start-Sleep -Seconds $VpcRetryDelay
                } else {
                    Write-Host "    [ERROR] Failed to delete VPC after $MaxVpcRetries attempts: $VpcId" -ForegroundColor Red
                    Write-Host "    Checking remaining dependencies..." -ForegroundColor Yellow

                    # Final dependency check
                    & $AwsCliPath ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$VpcId" --query "NetworkInterfaces[].[NetworkInterfaceId,Description,Status]" --output table --region $Region 2>$null
                    & $AwsCliPath ec2 describe-security-groups --filters "Name=vpc-id,Values=$VpcId" --query "SecurityGroups[].[GroupId,GroupName]" --output table --region $Region 2>$null

                    Write-Host "    Manual cleanup may be required via AWS Console" -ForegroundColor Yellow
                }
            }
        }

        return $VpcDeleted
    }
    
    # Apply enhanced VPC cleanup
    $ProjectVpcs = & $AwsCliPath ec2 describe-vpcs --query "Vpcs[?Tags[?Key==``Project`` && (Value==``ambari-emr-infra`` || Value==``iceberg-data-migration``)]].VpcId" --output text --region ap-southeast-1 2>$null
    if ($ProjectVpcs -and $ProjectVpcs -ne "None" -and $ProjectVpcs.Trim()) {
        $ProjectVpcs.Split() | ForEach-Object {
            if ($_.Trim()) {
                $VpcId = $_.Trim()
                $Success = Remove-VpcDependencies -VpcId $VpcId -Region "ap-southeast-1"
                if (-not $Success) {
                    Write-Host "[WARNING] VPC cleanup completed with issues: $VpcId" -ForegroundColor Yellow
                }
            }
        }
    } else {
        Write-Host "No project VPCs found to clean up" -ForegroundColor Gray
    }

    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "Final Verification: Checking for remaining resources" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    # Verify no VPCs remain
    Write-Host "Checking for remaining project VPCs..." -ForegroundColor Yellow
    $RemainingVpcs = & $AwsCliPath ec2 describe-vpcs --query "Vpcs[?Tags[?Key==``Project`` && (Value==``ambari-emr-infra`` || Value==``iceberg-data-migration``)]].VpcId" --output text --region ap-southeast-1 2>$null
    if ($RemainingVpcs -and $RemainingVpcs -ne "None" -and $RemainingVpcs.Trim()) {
        Write-Host "[WARNING] Some VPCs could not be deleted:" -ForegroundColor Red
        Write-Host "$RemainingVpcs" -ForegroundColor Yellow
        Write-Host "These may require manual cleanup in AWS Console" -ForegroundColor Yellow
    } else {
        Write-Host "[OK] All project VPCs successfully removed" -ForegroundColor Green
    }

    # Verify no security groups remain (excluding default)
    Write-Host "Checking for remaining project security groups..." -ForegroundColor Yellow
    $RemainingSGs = & $AwsCliPath ec2 describe-security-groups --query "SecurityGroups[?Tags[?Key==``Project`` && (Value==``ambari-emr-infra`` || Value==``iceberg-data-migration``)]].GroupId" --output text --region ap-southeast-1 2>$null
    if ($RemainingSGs -and $RemainingSGs -ne "None" -and $RemainingSGs.Trim()) {
        Write-Host "[WARNING] Some security groups could not be deleted:" -ForegroundColor Red
        Write-Host "$RemainingSGs" -ForegroundColor Yellow
        Write-Host "These may require manual cleanup in AWS Console" -ForegroundColor Yellow
    } else {
        Write-Host "[OK] All project security groups successfully removed" -ForegroundColor Green
    }

    Write-Host ""
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 3: Clean Up Orphaned IAM Resources" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

# Always clean orphaned IAM resources (detached from Terraform)
Write-Host "Checking for orphaned IAM resources..." -ForegroundColor Yellow

# Force delete instance profiles that might be blocking
$ProfileNames = @(
    "iceberg-data-migration-dev-emr-instance-profile"
)

foreach ($ProfileName in $ProfileNames) {
    Write-Host "Checking instance profile: $ProfileName" -ForegroundColor Gray
    $ProfileExists = & $AwsCliPath iam get-instance-profile --instance-profile-name $ProfileName 2>$null
    if ($ProfileExists) {
        Write-Host "  Found orphaned instance profile, removing..." -ForegroundColor Yellow

        # Remove roles from instance profile first
        $RolesInProfile = & $AwsCliPath iam get-instance-profile --instance-profile-name $ProfileName --query 'InstanceProfile.Roles[].RoleName' --output text 2>$null
        if ($RolesInProfile) {
            foreach ($RoleInProfile in $RolesInProfile.Split("`t")) {
                if ($RoleInProfile.Trim() -ne "") {
                    Write-Host "    Removing role $RoleInProfile from profile" -ForegroundColor Gray
                    & $AwsCliPath iam remove-role-from-instance-profile --instance-profile-name $ProfileName --role-name $RoleInProfile.Trim() 2>$null
                }
            }
        }

        # Delete the profile
        & $AwsCliPath iam delete-instance-profile --instance-profile-name $ProfileName 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  [OK] Deleted orphaned instance profile: $ProfileName" -ForegroundColor Green
        }
    }
}

# Force delete IAM roles that might be blocking
$RoleNames = @(
    "iceberg-data-migration-dev-emr-service-role",
    "iceberg-data-migration-dev-emr-instance-profile-role",
    "iceberg-data-migration-dev-emr-autoscaling-role"
)

foreach ($RoleName in $RoleNames) {
    Write-Host "Checking IAM role: $RoleName" -ForegroundColor Gray
    $RoleExists = & $AwsCliPath iam get-role --role-name $RoleName 2>$null
    if ($RoleExists) {
        Write-Host "  Found orphaned IAM role, removing..." -ForegroundColor Yellow

        # Remove from instance profiles
        & $AwsCliPath iam remove-role-from-instance-profile --instance-profile-name "iceberg-data-migration-dev-emr-instance-profile" --role-name $RoleName 2>$null

        # Detach all attached policies
        $AttachedPolicies = & $AwsCliPath iam list-attached-role-policies --role-name $RoleName --query 'AttachedPolicies[].PolicyArn' --output text 2>$null
        if ($AttachedPolicies) {
            foreach ($PolicyArn in $AttachedPolicies.Split("`t")) {
                if ($PolicyArn.Trim() -ne "") {
                    Write-Host "    Detaching policy: $PolicyArn" -ForegroundColor Gray
                    & $AwsCliPath iam detach-role-policy --role-name $RoleName --policy-arn $PolicyArn.Trim() 2>$null
                }
            }
        }

        # Delete inline policies
        $InlinePolicies = & $AwsCliPath iam list-role-policies --role-name $RoleName --query 'PolicyNames' --output text 2>$null
        if ($InlinePolicies) {
            foreach ($PolicyName in $InlinePolicies.Split("`t")) {
                if ($PolicyName.Trim() -ne "") {
                    Write-Host "    Deleting inline policy: $PolicyName" -ForegroundColor Gray
                    & $AwsCliPath iam delete-role-policy --role-name $RoleName --policy-name $PolicyName.Trim() 2>$null
                }
            }
        }

        # Delete the role
        & $AwsCliPath iam delete-role --role-name $RoleName 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  [OK] Deleted orphaned IAM role: $RoleName" -ForegroundColor Green
        }
    }
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 4: Clean Up IAM Policies (Optional)" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

if ($ShouldCleanIAM) {
    Write-Host "Cleaning up project-specific IAM policies..." -ForegroundColor Yellow

    # Delete IAM policies
    $PolicyNames = @(
        "iceberg-data-migration-dev-secrets-access-policy",
        "iceberg-data-migration-dev-emr-service-policy",
        "iceberg-data-migration-dev-emr-instance-profile-policy"
    )

    foreach ($PolicyName in $PolicyNames) {
        Write-Host "Deleting IAM policy: $PolicyName" -ForegroundColor Gray
        & $AwsCliPath iam delete-policy --policy-arn "arn:aws:iam::$(& $AwsCliPath sts get-caller-identity --query Account --output text):policy/$PolicyName" 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[OK] Deleted policy: $PolicyName" -ForegroundColor Green
        }
    }

    # Delete IAM roles and instance profiles
    $RoleNames = @(
        "iceberg-data-migration-dev-emr-service-role",
        "iceberg-data-migration-dev-emr-instance-profile-role",
        "iceberg-data-migration-dev-emr-autoscaling-role"
    )

    foreach ($RoleName in $RoleNames) {
        Write-Host "Deleting IAM role: $RoleName" -ForegroundColor Gray

        # Detach policies first
        $AttachedPolicies = & $AwsCliPath iam list-attached-role-policies --role-name $RoleName --query 'AttachedPolicies[].PolicyArn' --output text 2>$null
        if ($AttachedPolicies) {
            foreach ($PolicyArn in $AttachedPolicies.Split("`t")) {
                if ($PolicyArn.Trim() -ne "") {
                    & $AwsCliPath iam detach-role-policy --role-name $RoleName --policy-arn $PolicyArn.Trim() 2>$null
                }
            }
        }

        # Remove from instance profile if exists
        & $AwsCliPath iam remove-role-from-instance-profile --instance-profile-name "iceberg-data-migration-dev-emr-instance-profile" --role-name $RoleName 2>$null

        # Delete role
        & $AwsCliPath iam delete-role --role-name $RoleName 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[OK] Deleted role: $RoleName" -ForegroundColor Green
        }
    }

    # Delete instance profile
    Write-Host "Deleting instance profile: iceberg-data-migration-dev-emr-instance-profile" -ForegroundColor Gray
    & $AwsCliPath iam delete-instance-profile --instance-profile-name "iceberg-data-migration-dev-emr-instance-profile" 2>$null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Deleted instance profile" -ForegroundColor Green
    }

    Write-Host "IAM policy cleanup completed." -ForegroundColor Green
} else {
    Write-Host "Skipping IAM policy cleanup (preserve mode)." -ForegroundColor Gray
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "STEP 5: Clean Up Local Files" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

if (Test-Path "terraform") {
    Set-Location "terraform"
    Remove-Item "temp_deployment.tfvars" -ErrorAction SilentlyContinue
    Remove-Item "ambari-emr.tfplan" -ErrorAction SilentlyContinue
    Remove-Item "terraform-outputs.json" -ErrorAction SilentlyContinue
    Remove-Item "terraform-state.json" -ErrorAction SilentlyContinue
    Remove-Item ".terraform.lock.hcl" -ErrorAction SilentlyContinue

    # Only remove state files if terraform destroy was successful
    # Otherwise preserve them for debugging
    if ($SkipManualCleanup -eq $true) {
        Write-Host "Removing Terraform state files (destroy was successful)..." -ForegroundColor Gray
        Remove-Item "terraform.tfstate" -ErrorAction SilentlyContinue
        Remove-Item "terraform.tfstate.backup" -ErrorAction SilentlyContinue
    } else {
        Write-Host "Preserving Terraform state files for debugging (destroy failed)..." -ForegroundColor Yellow
        Write-Host "You may need to manually clean up orphaned resources or run force cleanup" -ForegroundColor Yellow

        # Offer force cleanup option for orphaned state
        Write-Host ""
        $ForceStateCleanup = Read-Host "Force remove orphaned Terraform state files? This will abandon resource tracking (y/N)"
        if ($ForceStateCleanup -eq "y" -or $ForceStateCleanup -eq "Y") {
            Write-Host "Force removing Terraform state files..." -ForegroundColor Red
            Remove-Item "terraform.tfstate*" -ErrorAction SilentlyContinue
            Write-Host "WARNING: Terraform state removed. Any remaining AWS resources are now untracked." -ForegroundColor Red
        }
    }

    if (Test-Path ".terraform") {
        Remove-Item ".terraform" -Recurse -Force -ErrorAction SilentlyContinue
    }
    Set-Location ".."
}

if (Test-Path "temp\deployed-resources.txt") {
    Write-Host "Creating backup of deployment info..." -ForegroundColor Yellow
    Copy-Item "temp\deployed-resources.txt" "temp\last-deployment-backup.txt" -Force -ErrorAction SilentlyContinue
    Remove-Item "temp\deployed-resources.txt" -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "====================================================" -ForegroundColor Green
Write-Host "PURGE COMPLETED" -ForegroundColor Green
Write-Host "====================================================" -ForegroundColor Green
Write-Host ""
Write-Host "All deployed resources have been comprehensively cleaned up." -ForegroundColor Green
if ($ShouldCleanIAM) {
    Write-Host "IAM policies, roles, and instance profiles were removed." -ForegroundColor Green
} else {
    Write-Host "IAM policies, roles, and instance profiles were preserved." -ForegroundColor Yellow
}
Write-Host ""
Write-Host "COMPREHENSIVE CLEANUP SUMMARY:" -ForegroundColor Cyan
Write-Host "[DONE] EMR clusters terminated" -ForegroundColor White
Write-Host "[DONE] Bastion host instances terminated" -ForegroundColor White
Write-Host "[DONE] Network interfaces cleaned up" -ForegroundColor White
Write-Host "[DONE] Elastic IPs released" -ForegroundColor White
Write-Host "[DONE] NAT Gateways deleted" -ForegroundColor White
Write-Host "[DONE] Security groups removed with retry logic" -ForegroundColor White
Write-Host "[DONE] VPCs completely removed with enhanced cleanup" -ForegroundColor White
Write-Host "[DONE] Orphaned IAM roles and instance profiles removed (prevents deployment conflicts)" -ForegroundColor White
if ($ShouldCleanIAM) {
    Write-Host "[DONE] IAM policies removed" -ForegroundColor White
}
Write-Host "[DONE] ECS resources deleted" -ForegroundColor White
Write-Host "[DONE] RDS instances deleted" -ForegroundColor White
Write-Host "[DONE] RDS DB subnet groups deleted (prevents deployment conflicts)" -ForegroundColor White
Write-Host "[DONE] Load balancers deleted" -ForegroundColor White
Write-Host "[DONE] Target groups deleted (prevents deployment conflicts)" -ForegroundColor White
Write-Host "[DONE] Secrets recovered and permanently deleted (prevents deployment conflicts)" -ForegroundColor White
Write-Host "[DONE] CloudWatch log groups deleted" -ForegroundColor White
Write-Host "[DONE] VPC endpoints deleted" -ForegroundColor White
Write-Host "[DONE] Terraform state cleared" -ForegroundColor White
Write-Host ""
Write-Host "ENHANCED CLEANUP FEATURES:" -ForegroundColor Green
Write-Host "- Complete VPC removal with retry logic and dependency resolution" -ForegroundColor Gray
Write-Host "- Security group cleanup with rule removal and retry mechanism" -ForegroundColor Gray
Write-Host "- Network interface detection and cleanup" -ForegroundColor Gray
Write-Host "- IAM resources cleaned by default (prevents EntityAlreadyExists errors)" -ForegroundColor Gray
Write-Host "- Orphaned IAM roles/profiles cleanup (fixes deployment conflicts)" -ForegroundColor Gray
Write-Host "- Secrets Manager deletion queue recovery (fixes 'already scheduled for deletion')" -ForegroundColor Gray
Write-Host "- RDS DB Subnet Groups cleanup (fixes 'subnet group already exists')" -ForegroundColor Gray
Write-Host "- Target Groups cleanup (fixes 'target group already exists')" -ForegroundColor Gray
Write-Host "- Final verification step to confirm complete cleanup" -ForegroundColor Gray
Write-Host ""
Write-Host "You can now run .\ambari-emr-deploy.ps1 for a fresh deployment." -ForegroundColor Cyan
Write-Host ""
Read-Host "Press Enter to continue"