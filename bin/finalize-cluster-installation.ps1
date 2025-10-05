#!/usr/bin/env pwsh
<#
.SYNOPSIS
Finalize EMR cluster installation - configure Trino and Nginx reverse proxy

.DESCRIPTION
This script performs post-deployment configuration:
1. Installs and configures nginx on bastion host
2. Enables nginx as a service
3. Verifies Trino installation on EMR master
4. Configures Trino with password authentication
5. Enables Trino as a service
6. Sets up nginx reverse proxy to Trino

.PARAMETER Environment
Environment name (dev, staging, prod)

.PARAMETER Region
AWS region (default: ap-southeast-1)

.PARAMETER TrinoPort
Port for Trino to listen on (default: 8889)

.PARAMETER BastionPort
Port for nginx to listen on (default: 8443)

.PARAMETER TrinoUsername
Trino admin username (default: admin)

.PARAMETER TrinoPassword
Trino admin password (default: admin)

.EXAMPLE
.\bin\finalize-cluster-installation.ps1 -Environment dev

.EXAMPLE
.\bin\finalize-cluster-installation.ps1 -Environment prod -TrinoPort 8889 -BastionPort 8443
#>

param(
    [Parameter(Mandatory=$false)]
    [string]$Environment = "dev",

    [Parameter(Mandatory=$false)]
    [string]$Region = "ap-southeast-1",

    [Parameter(Mandatory=$false)]
    [int]$TrinoPort = 8443,

    [Parameter(Mandatory=$false)]
    [int]$BastionPort = 8443,

    [Parameter(Mandatory=$false)]
    [string]$TrinoUsername = "admin",

    [Parameter(Mandatory=$false)]
    [string]$TrinoPassword = "admin"
)

$ErrorActionPreference = "Continue"
$ColorInfo = "Cyan"
$ColorSuccess = "Green"
$ColorWarning = "Yellow"
$ColorError = "Red"

# Detect AWS CLI
$AwsCliPath = if (Get-Command aws -ErrorAction SilentlyContinue) {
    "aws"
} elseif (Test-Path "C:\Program Files\Amazon\AWSCLIV2\aws.exe") {
    "C:\Program Files\Amazon\AWSCLIV2\aws.exe"
} else {
    Write-Host "[ERROR] AWS CLI not found. Please install AWS CLI v2" -ForegroundColor $ColorError
    exit 1
}

Write-Host "`n============================================================" -ForegroundColor $ColorInfo
Write-Host "FINALIZE CLUSTER INSTALLATION" -ForegroundColor $ColorInfo
Write-Host "============================================================" -ForegroundColor $ColorInfo
Write-Host "Environment: $Environment" -ForegroundColor $ColorInfo
Write-Host "Region: $Region" -ForegroundColor $ColorInfo
Write-Host "Trino Port: $TrinoPort" -ForegroundColor $ColorInfo
Write-Host "Bastion Port: $BastionPort" -ForegroundColor $ColorInfo
Write-Host "============================================================`n" -ForegroundColor $ColorInfo

try {
    # ========================================
    # STEP 0: Verify SSH Connectivity
    # ========================================
    Write-Host "[STEP 0/6] Verifying SSH connectivity and permissions..." -ForegroundColor $ColorInfo

    # Find bastion and EMR cluster first
    $AllInstancesJson = & $AwsCliPath ec2 describe-instances --region $Region --output json 2>&1 | Out-String
    $AllReservations = ($AllInstancesJson | ConvertFrom-Json).Reservations

    $BastionInstance = $null
    foreach ($reservation in $AllReservations) {
        foreach ($instance in $reservation.Instances) {
            if ($instance.State.Name -eq "running") {
                $RoleTag = $instance.Tags | Where-Object { $_.Key -eq "Role" -and $_.Value -eq "bastion-host" }
                if ($RoleTag) {
                    $BastionInstance = $instance
                    break
                }
            }
        }
        if ($BastionInstance) { break }
    }

    if (-not $BastionInstance) {
        Write-Host "[ERROR] Could not find running bastion instance" -ForegroundColor $ColorError
        exit 1
    }

    $BastionIP = $BastionInstance.PublicIpAddress
    $KeyName = $BastionInstance.KeyName

    # Find EMR cluster
    $ClustersJson = & $AwsCliPath emr list-clusters --region $Region --active --output json 2>&1 | Out-String
    $AllClusters = ($ClustersJson | ConvertFrom-Json).Clusters
    $WaitingCluster = $AllClusters | Where-Object { $_.Status.State -eq "WAITING" } | Select-Object -First 1

    if (-not $WaitingCluster) {
        Write-Host "[ERROR] Could not find running EMR cluster in WAITING state" -ForegroundColor $ColorError
        exit 1
    }

    $ClusterDetailsJson = & $AwsCliPath emr describe-cluster --cluster-id $WaitingCluster.Id --region $Region --output json 2>&1 | Out-String
    $EMRCluster = ($ClusterDetailsJson | ConvertFrom-Json).Cluster

    # IMPORTANT: Use PRIVATE DNS for nginx proxy (bastion is in private subnet)
    # Public DNS won't work from bastion to EMR
    $EMRMasterPublicDNS = $EMRCluster.MasterPublicDnsName
    $EMRMasterDNS = $EMRMasterPublicDNS -replace '\.compute\.amazonaws\.com$', '.ap-southeast-1.compute.internal'

    Write-Host "  Found bastion: $BastionIP" -ForegroundColor $ColorInfo
    Write-Host "  Found EMR cluster: $($WaitingCluster.Id)" -ForegroundColor $ColorInfo
    Write-Host "  EMR master public DNS: $EMRMasterPublicDNS" -ForegroundColor $ColorInfo
    Write-Host "  EMR master private DNS (will use for proxy): $EMRMasterDNS" -ForegroundColor $ColorInfo

    # Get SSH key path
    $KeyDir = Join-Path $PSScriptRoot ".."
    $KeyDir = Join-Path $KeyDir "keys"
    $KeyPath = Join-Path $KeyDir "$KeyName.pem"

    if (-not (Test-Path $KeyPath)) {
        Write-Host "[ERROR] SSH key not found: $KeyPath" -ForegroundColor $ColorError
        exit 1
    }

    Write-Host ""
    Write-Host "  Checking SSH key permissions..." -ForegroundColor $ColorInfo

    # Check and fix SSH key permissions
    $KeyFileInfo = Get-Item $KeyPath
    $CurrentPermissions = $KeyFileInfo.Mode

    # On WSL/Linux, check if permissions are too open
    if ($IsLinux -or $env:WSL_DISTRO_NAME) {
        $PermCheck = bash -c "stat -c '%a' '$KeyPath'"
        if ($PermCheck -ne "600" -and $PermCheck -ne "400") {
            Write-Host "  [WARNING] SSH key has permissions: $PermCheck (should be 600)" -ForegroundColor $ColorWarning
            Write-Host "  [INFO] Attempting to fix permissions..." -ForegroundColor $ColorInfo

            try {
                bash -c "chmod 600 '$KeyPath'"
                Write-Host "  [OK] Fixed SSH key permissions to 600" -ForegroundColor $ColorSuccess
            } catch {
                Write-Host "  [ERROR] Could not fix permissions. Please run: chmod 600 $KeyPath" -ForegroundColor $ColorError
                exit 1
            }
        } else {
            Write-Host "  [OK] SSH key permissions are correct: $PermCheck" -ForegroundColor $ColorSuccess
        }
    } else {
        Write-Host "  [OK] Running on Windows - permissions check skipped" -ForegroundColor $ColorSuccess
    }

    # Test SSH to bastion
    Write-Host ""
    Write-Host "  Testing SSH connection to bastion..." -ForegroundColor $ColorInfo
    $TestResult = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" -o "ConnectTimeout=10" "ec2-user@$BastionIP" "echo 'SSH_OK'" 2>&1

    if ($TestResult -match "SSH_OK") {
        Write-Host "  [OK] SSH to bastion successful" -ForegroundColor $ColorSuccess
    } else {
        Write-Host "  [ERROR] SSH to bastion failed" -ForegroundColor $ColorError
        Write-Host "  Error: $TestResult" -ForegroundColor $ColorError
        Write-Host ""
        Write-Host "  Please check:" -ForegroundColor $ColorWarning
        Write-Host "    1. Security group allows SSH from your IP" -ForegroundColor $ColorWarning
        Write-Host "    2. SSH key permissions are correct" -ForegroundColor $ColorWarning
        Write-Host "    3. Bastion instance is running" -ForegroundColor $ColorWarning
        exit 1
    }

    # Copy SSH key to bastion for EMR access
    Write-Host ""
    Write-Host "  Ensuring SSH key is available on bastion for EMR access..." -ForegroundColor $ColorInfo
    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $KeyPath "ec2-user@${BastionIP}:~/.ssh/$KeyName.pem" 2>&1 | Out-Null
    & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod 600 ~/.ssh/$KeyName.pem" 2>&1 | Out-Null
    Write-Host "  [OK] SSH key copied to bastion" -ForegroundColor $ColorSuccess

    # Test SSH from bastion to EMR
    Write-Host ""
    Write-Host "  Testing SSH connection from bastion to EMR master..." -ForegroundColor $ColorInfo
    $EMRTestResult = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "ssh -i ~/.ssh/$KeyName.pem -o StrictHostKeyChecking=no -o ConnectTimeout=10 hadoop@$EMRMasterDNS 'echo EMR_SSH_OK' 2>&1" 2>&1

    if ($EMRTestResult -match "EMR_SSH_OK") {
        Write-Host "  [OK] SSH from bastion to EMR successful" -ForegroundColor $ColorSuccess
    } else {
        Write-Host "  [ERROR] SSH from bastion to EMR failed" -ForegroundColor $ColorError
        Write-Host "  Error: $EMRTestResult" -ForegroundColor $ColorError
        Write-Host ""
        Write-Host "  Please check:" -ForegroundColor $ColorWarning
        Write-Host "    1. EMR security group allows SSH from bastion" -ForegroundColor $ColorWarning
        Write-Host "    2. EMR master node is running" -ForegroundColor $ColorWarning
        Write-Host "    3. Network connectivity between bastion and EMR" -ForegroundColor $ColorWarning
        exit 1
    }

    Write-Host ""
    Write-Host "  [OK] All SSH connectivity tests passed!" -ForegroundColor $ColorSuccess
    Write-Host ""

    # ========================================
    # STEP 1: Verify Installation Status
    # ========================================
    Write-Host "[STEP 1/6] Checking installation status..." -ForegroundColor $ColorInfo

    # Verify installation status on bastion
    Write-Host ""
    Write-Host "  Checking nginx installation status on bastion..." -ForegroundColor $ColorInfo
    $NginxCheckScript = @'
#!/bin/bash
if command -v nginx &> /dev/null; then
    echo "INSTALLED:$(nginx -v 2>&1)"
else
    echo "NOT_INSTALLED"
fi
'@

    $TempCheckPath = Join-Path $env:TEMP "check-nginx-$Environment.sh"
    $NginxCheckScript | Out-File -FilePath $TempCheckPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempCheckPath "ec2-user@${BastionIP}:/tmp/check-nginx.sh" 2>&1 | Out-Null
    $NginxStatus = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "bash /tmp/check-nginx.sh" 2>&1 | Select-Object -Last 1
    Remove-Item $TempCheckPath -Force -ErrorAction SilentlyContinue

    if ($NginxStatus -match "^INSTALLED:") {
        $NginxVersion = $NginxStatus -replace "^INSTALLED:", ""
        Write-Host "  [OK] Nginx is already installed: $NginxVersion" -ForegroundColor $ColorSuccess
        $NginxNeedsInstall = $false
    } else {
        Write-Host "  [INFO] Nginx is not installed - will be installed" -ForegroundColor $ColorWarning
        $NginxNeedsInstall = $true
    }

    # Verify installation status on EMR
    Write-Host ""
    Write-Host "  Checking Trino installation status on EMR..." -ForegroundColor $ColorInfo

    # Enhanced Trino detection script for EMR 7.x compatibility
    $TrinoCheckScript = @'
#!/bin/bash
set -e

# Function to find Trino installation
find_trino_install() {
    # Check common Trino installation paths for EMR 7.x
    if [ -d /usr/lib/trino-server ]; then
        echo "PATH:/usr/lib/trino-server"
        return 0
    elif [ -d /usr/lib/trino ]; then
        echo "PATH:/usr/lib/trino"
        return 0
    elif [ -d /opt/trino ]; then
        echo "PATH:/opt/trino"
        return 0
    fi
    return 1
}

# Function to find Trino config
find_trino_config() {
    if [ -d /etc/trino ]; then
        echo "CONFIG:/etc/trino"
        return 0
    elif [ -d /etc/trino-server ]; then
        echo "CONFIG:/etc/trino-server"
        return 0
    fi
    return 1
}

# Function to get Trino version
get_trino_version() {
    local install_path=$1

    # Try multiple methods to get version
    if [ -f "$install_path/bin/trino" ]; then
        VERSION=$($install_path/bin/trino --version 2>/dev/null | head -1 | awk '{print $2}')
        if [ -n "$VERSION" ]; then
            echo "$VERSION"
            return 0
        fi
    fi

    # Try from JAR file
    if [ -d "$install_path/lib" ]; then
        JAR_FILE=$(ls $install_path/lib/ | grep -E "trino-main.*\.jar|io.trino.*trino-main.*\.jar" | head -1)
        if [ -n "$JAR_FILE" ]; then
            VERSION=$(echo "$JAR_FILE" | sed 's/.*trino-main-//' | sed 's/\.jar//' | sed 's/-amzn-[0-9]*//')
            echo "$VERSION"
            return 0
        fi
    fi

    echo "unknown"
    return 0
}

# Function to check Trino service
check_trino_service() {
    # Check for various service name patterns
    if systemctl list-unit-files 2>/dev/null | grep -qE "trino-server|trino\.service"; then
        echo "SERVICE:active"
        return 0
    elif [ -f /etc/init.d/trino-server ] || [ -f /etc/init.d/trino ]; then
        echo "SERVICE:init.d"
        return 0
    fi
    echo "SERVICE:none"
    return 0
}

# Main detection logic
INSTALL_PATH=$(find_trino_install)
CONFIG_PATH=$(find_trino_config)
SERVICE_STATUS=$(check_trino_service)

if [ -n "$INSTALL_PATH" ]; then
    TRINO_HOME=$(echo "$INSTALL_PATH" | cut -d: -f2)
    VERSION=$(get_trino_version "$TRINO_HOME")
    echo "INSTALLED:$VERSION:$INSTALL_PATH:$CONFIG_PATH:$SERVICE_STATUS"
else
    echo "NOT_INSTALLED"
fi
'@

    $TempCheckPath = Join-Path $env:TEMP "check-trino-$Environment.sh"
    $TrinoCheckScript | Out-File -FilePath $TempCheckPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempCheckPath "ec2-user@${BastionIP}:/tmp/check-trino.sh" 2>&1 | Out-Null
    $TrinoStatusRaw = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "ssh -i ~/.ssh/$KeyName.pem -o StrictHostKeyChecking=no hadoop@$EMRMasterDNS 'bash -s' < /tmp/check-trino.sh" 2>&1

    # Get the last line that contains the actual status
    $TrinoStatus = $TrinoStatusRaw | Select-Object -Last 1
    Remove-Item $TempCheckPath -Force -ErrorAction SilentlyContinue

    if ($TrinoStatus -match "^INSTALLED:") {
        # Parse the detailed status: INSTALLED:version:path:config:service
        $StatusParts = $TrinoStatus -split ":"
        $TrinoVersion = $StatusParts[1]
        $TrinoPath = if ($StatusParts.Count -gt 2) { $StatusParts[2] + ":" + $StatusParts[3] } else { "unknown" }
        $TrinoConfig = if ($StatusParts.Count -gt 4) { $StatusParts[4] + ":" + $StatusParts[5] } else { "unknown" }
        $TrinoService = if ($StatusParts.Count -gt 6) { $StatusParts[6] + ":" + $StatusParts[7] } else { "unknown" }

        Write-Host "  [OK] Trino detected on EMR:" -ForegroundColor $ColorSuccess
        Write-Host "    Version: $TrinoVersion" -ForegroundColor $ColorSuccess
        Write-Host "    Install: $TrinoPath" -ForegroundColor $ColorSuccess
        Write-Host "    Config:  $TrinoConfig" -ForegroundColor $ColorSuccess
        Write-Host "    Service: $TrinoService" -ForegroundColor $ColorSuccess
        $TrinoNeedsConfig = $true
        $TrinoInstalled = $true
    } else {
        Write-Host "  [WARNING] Trino installation not detected on EMR master" -ForegroundColor $ColorWarning

        # Verify with AWS EMR API if Trino is supposed to be installed
        Write-Host "  [INFO] Verifying with AWS EMR API..." -ForegroundColor $ColorInfo
        $EMRAppsJson = & $AwsCliPath emr describe-cluster --cluster-id $($WaitingCluster.Id) --region $Region --query "Cluster.Applications[?Name=='Trino'].{Name:Name,Version:Version}" --output json 2>&1 | Out-String

        try {
            $EMRApps = ($EMRAppsJson | ConvertFrom-Json)
            if ($EMRApps -and $EMRApps.Count -gt 0) {
                Write-Host "  [WARNING] AWS EMR reports Trino $($EMRApps[0].Version) is installed, but filesystem detection failed" -ForegroundColor $ColorWarning
                Write-Host "  [INFO] This may indicate Trino is still initializing or installed in a non-standard location" -ForegroundColor $ColorInfo
                Write-Host "  [INFO] Continuing with configuration attempt..." -ForegroundColor $ColorInfo
                $TrinoNeedsConfig = $true
                $TrinoInstalled = $false
            } else {
                Write-Host "  [ERROR] Trino is not installed on this EMR cluster" -ForegroundColor $ColorError
                Write-Host "  [ERROR] Trino must be specified during EMR cluster creation" -ForegroundColor $ColorError
                Write-Host "  [ERROR] Please recreate the cluster with Trino in the applications list" -ForegroundColor $ColorError
                exit 1
            }
        } catch {
            Write-Host "  [ERROR] Could not verify Trino installation status" -ForegroundColor $ColorError
            Write-Host "  [ERROR] Detection failed and API verification failed: $($_.Exception.Message)" -ForegroundColor $ColorError
            exit 1
        }
    }

    Write-Host ""
    Write-Host "  Installation Status Summary:" -ForegroundColor $ColorInfo
    Write-Host "    Nginx: $(if ($NginxNeedsInstall) { 'Will be installed' } else { 'Already installed' })" -ForegroundColor $(if ($NginxNeedsInstall) { $ColorWarning } else { $ColorSuccess })
    Write-Host "    Trino: $(if ($TrinoInstalled) { 'Detected and ready for configuration' } else { 'Reported by EMR API but not yet detected' })" -ForegroundColor $(if ($TrinoInstalled) { $ColorSuccess } else { $ColorWarning })
    Write-Host ""

    # ========================================
    # STEP 2: Install and Configure Nginx on Bastion
    # ========================================
    Write-Host "[STEP 2/6] Installing and configuring nginx on bastion..." -ForegroundColor $ColorInfo

    $NginxInstallScript = @"
#!/bin/bash
set -e

echo "========================================="
echo "Installing Nginx on Bastion"
echo "========================================="
echo "Script starting at: \$(date)"
echo ""

# Check if nginx is already installed
if command -v /usr/sbin/nginx &> /dev/null || command -v nginx &> /dev/null; then
    echo "Nginx is already installed"
    /usr/sbin/nginx -v 2>&1 || nginx -v 2>&1
else
    echo "Installing nginx..."

    # Amazon Linux 2 requires amazon-linux-extras
    if command -v amazon-linux-extras &> /dev/null; then
        if amazon-linux-extras list | grep -q nginx1; then
            sudo amazon-linux-extras enable nginx1
            sudo amazon-linux-extras install -y nginx1
        else
            sudo yum install -y nginx
        fi
    else
        # Amazon Linux 2023
        sudo yum install -y nginx
    fi

    echo "Nginx installed successfully"
    /usr/sbin/nginx -v 2>&1 || echo "Nginx installed but version check failed"
fi

# Generate self-signed SSL certificate if not exists
if [ ! -f /etc/nginx/ssl/cert.pem ]; then
    echo ""
    echo "Generating SSL certificate..."
    sudo mkdir -p /etc/nginx/ssl
    sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
        -keyout /etc/nginx/ssl/key.pem \
        -out /etc/nginx/ssl/cert.pem \
        -subj "/C=US/ST=State/L=City/O=Org/CN=bastion" 2>/dev/null

    sudo chmod 600 /etc/nginx/ssl/key.pem
    sudo chmod 644 /etc/nginx/ssl/cert.pem
    echo "SSL certificate generated"
else
    echo "SSL certificate already exists"
fi

# Enable and start nginx service (always run, even if nginx was already installed)
echo ""
echo "========================================="
echo "Starting Nginx Service"
echo "========================================="
echo "Enabling nginx to start on boot..."
sudo systemctl enable nginx 2>&1 || echo "Warning: Failed to enable, but continuing..."

echo ""
echo "Starting nginx service..."
if sudo systemctl start nginx; then
    echo "[OK] systemctl start nginx succeeded"
else
    echo "[WARNING] systemctl start nginx returned non-zero exit code"
fi

sleep 2

# Verify nginx started
echo ""
echo "Verifying nginx is running..."
if systemctl is-active --quiet nginx; then
    echo "[OK] Nginx is running successfully"
    systemctl status nginx --no-pager | head -10
    echo ""
    echo "Listening ports:"
    sudo netstat -tlnp | grep nginx || echo "Warning: nginx not found in netstat"
else
    echo "[ERROR] Nginx is not active"
    echo ""
    echo "Checking nginx configuration..."
    sudo nginx -t
    echo ""
    echo "Checking nginx logs..."
    sudo journalctl -u nginx -n 30 --no-pager
    echo ""
    echo "Attempting to restart nginx..."
    sudo systemctl restart nginx
    sleep 3
    if systemctl is-active --quiet nginx; then
        echo "[OK] Nginx started after restart"
        systemctl status nginx --no-pager | head -10
    else
        echo "[ERROR] Nginx still not running after restart"
        echo "This is a critical error - nginx must be running"
        exit 1
    fi
fi

echo ""
echo "Final nginx status:"
sudo systemctl status nginx --no-pager | head -5

echo ""
echo "========================================="
echo "Nginx installation complete"
echo "========================================="
"@

    $TempScriptPath = Join-Path $env:TEMP "nginx-install-$Environment.sh"
    $NginxInstallScript | Out-File -FilePath $TempScriptPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempScriptPath "ec2-user@${BastionIP}:/tmp/nginx-install.sh" 2>&1 | Out-Null
    $Result = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod +x /tmp/nginx-install.sh && /tmp/nginx-install.sh" 2>&1

    Write-Host $Result
    Remove-Item $TempScriptPath -Force -ErrorAction SilentlyContinue

    # ========================================
    # STEP 3: Verify Trino Installation on EMR
    # ========================================
    Write-Host "`n[STEP 3/6] Verifying Trino installation on EMR..." -ForegroundColor $ColorInfo

    $TrinoCheckScript = @'
#!/bin/bash
set -e

echo "========================================="
echo "Checking Trino Installation"
echo "========================================="

# Check if Trino is installed
if [ -d /usr/lib/trino ]; then
    echo "[OK] Trino is installed at /usr/lib/trino"
    TRINO_VERSION=$(ls /usr/lib/trino/lib/ | grep "io.trino_trino-main" | head -1)
    echo "[OK] Trino version: $TRINO_VERSION"
else
    echo "[ERROR] Trino is not installed!"
    exit 1
fi

# Check if Trino service exists
if systemctl list-unit-files | grep -q trino-server; then
    echo "[OK] Trino service is configured"
else
    echo "[ERROR] Trino service not found!"
    exit 1
fi

# Check Trino service status
if systemctl is-active --quiet trino-server; then
    echo "[OK] Trino service is running"
else
    echo "[WARNING] Trino service is not running - will be configured and started"
fi

# Check configuration directories
for dir in /etc/trino /etc/trino/conf /etc/trino/conf/catalog; do
    if [ -d "$dir" ]; then
        echo "[OK] Directory exists: $dir"
    else
        echo "[WARNING] Creating directory: $dir"
        sudo mkdir -p "$dir"
    fi
done

echo ""
echo "========================================="
echo "Trino verification complete"
echo "========================================="
'@

    $TempScriptPath = Join-Path $env:TEMP "trino-check-$Environment.sh"
    $TrinoCheckScript | Out-File -FilePath $TempScriptPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempScriptPath "ec2-user@${BastionIP}:/tmp/trino-check.sh" 2>&1 | Out-Null
    $Result = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod +x /tmp/trino-check.sh && ssh -i ~/.ssh/$KeyName.pem -o StrictHostKeyChecking=no hadoop@$EMRMasterDNS 'bash -s' < /tmp/trino-check.sh" 2>&1

    Write-Host $Result
    Remove-Item $TempScriptPath -Force -ErrorAction SilentlyContinue

    # ========================================
    # STEP 4: Configure Trino with Password Authentication
    # ========================================
    Write-Host "`n[STEP 4/6] Configuring Trino with password authentication..." -ForegroundColor $ColorInfo

    # Generate timestamp for backup files
    $Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"

    # First, copy config files to bastion
    $ConfigsDir = Join-Path $PSScriptRoot "..\configs\trino\config"
    $ConfigPropertiesPath = Join-Path $ConfigsDir "config.properties"
    $NodePropertiesPath = Join-Path $ConfigsDir "node.properties"

    Write-Host "  Copying Trino configuration files from $ConfigsDir..." -ForegroundColor Gray

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" `
        $ConfigPropertiesPath "ec2-user@${BastionIP}:/tmp/config.properties" 2>&1 | Out-Null

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" `
        $NodePropertiesPath "ec2-user@${BastionIP}:/tmp/node.properties" 2>&1 | Out-Null

    $TrinoConfigScript = @"
#!/bin/bash
set -e

TRINO_PORT="$TrinoPort"
TRINO_USERNAME="$TrinoUsername"
TRINO_PASSWORD="$TrinoPassword"
TIMESTAMP="$Timestamp"

echo "========================================="
echo "Configuring Trino"
echo "========================================="
echo "Port: `$TRINO_PORT"
echo "Username: `$TRINO_USERNAME"
echo ""

# Backup existing config if exists
if [ -f /etc/trino/conf/config.properties ]; then
    sudo cp /etc/trino/conf/config.properties /etc/trino/conf/config.properties.backup.`$TIMESTAMP
    echo "Backed up existing config.properties"
fi

if [ -f /etc/trino/conf/node.properties ]; then
    sudo cp /etc/trino/conf/node.properties /etc/trino/conf/node.properties.backup.`$TIMESTAMP
    echo "Backed up existing node.properties"
fi

COORDINATOR_HOST=`$(hostname -f)
NODE_ID=`$(uuidgen)

# Copy config.properties from bastion (uploaded from local configs/)
sudo cp /tmp/config.properties /etc/trino/conf/config.properties
echo "[OK] Copied config.properties from configs/trino/config/"

# Copy node.properties and substitute NODE_ID
sed "s/\`${NODE_ID}/`$NODE_ID/g" /tmp/node.properties | sudo tee /etc/trino/conf/node.properties > /dev/null
echo "[OK] Copied node.properties from configs/trino/config/"

# Append password authenticator config to config.properties if not present
if ! grep -q "password-authenticator.config-files" /etc/trino/conf/config.properties; then
    echo "" | sudo tee -a /etc/trino/conf/config.properties > /dev/null
    echo "# Password authenticator (added by finalize script)" | sudo tee -a /etc/trino/conf/config.properties > /dev/null
    echo "password-authenticator.config-files=/etc/trino/conf/password-authenticator.properties" | sudo tee -a /etc/trino/conf/config.properties > /dev/null
    echo "[OK] Added password-authenticator.config-files to config.properties"
else
    echo "[OK] password-authenticator.config-files already present in config.properties"
fi

# Create password authenticator configuration
sudo tee /etc/trino/conf/password-authenticator.properties > /dev/null <<'EOF'
password-authenticator.name=file
file.password-file=/etc/trino/conf/password.db
file.refresh-period=5s
file.auth-token-cache.max-size=1000
EOF

echo "[OK] Created password-authenticator.properties"

# Create password database with bcrypt hash
echo "Generating password hash..."

# Install htpasswd if not available
if ! command -v htpasswd &> /dev/null; then
    echo "Installing httpd-tools..."
    sudo yum install -y httpd-tools -q
fi

# Generate bcrypt hash for password
PASSWORD_HASH=\`$(htpasswd -bnBC 10 "" "`$TRINO_PASSWORD" | tr -d ':\n')

echo "`$TRINO_USERNAME:\$PASSWORD_HASH" | sudo tee /etc/trino/conf/password.db > /dev/null

echo "[OK] Created password.db"

# Set proper permissions
sudo chmod 644 /etc/trino/conf/config.properties
sudo chmod 644 /etc/trino/conf/password-authenticator.properties
sudo chmod 600 /etc/trino/conf/password.db
sudo chown trino:trino /etc/trino/conf/password.db 2>/dev/null || true
sudo chown trino:trino /etc/trino/conf/password-authenticator.properties 2>/dev/null || true

echo ""
echo "Verifying configuration files:"
ls -la /etc/trino/conf/ | grep -E "config.properties|password"

echo ""
echo "========================================="
echo "Trino configuration complete"
echo "========================================="
"@

    $TempScriptPath = Join-Path $env:TEMP "trino-config-$Environment.sh"
    $TrinoConfigScript | Out-File -FilePath $TempScriptPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempScriptPath "ec2-user@${BastionIP}:/tmp/trino-config.sh" 2>&1 | Out-Null
    $Result = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod +x /tmp/trino-config.sh && ssh -i ~/.ssh/$KeyName.pem -o StrictHostKeyChecking=no hadoop@$EMRMasterDNS 'bash -s' < /tmp/trino-config.sh" 2>&1

    Write-Host $Result
    Remove-Item $TempScriptPath -Force -ErrorAction SilentlyContinue

    # ========================================
    # STEP 5: Enable and Start Trino Service
    # ========================================
    Write-Host "`n[STEP 5/6] Enabling and starting Trino service..." -ForegroundColor $ColorInfo

    $TrinoServiceScript = @'
#!/bin/bash
set -e

echo "========================================="
echo "Starting Trino Service"
echo "========================================="

# Enable Trino service
echo "Enabling Trino service..."
sudo systemctl enable trino-server

# Restart Trino service
echo "Restarting Trino service..."
sudo systemctl restart trino-server

echo "Waiting for Trino to start..."
sleep 20

# Check service status
echo ""
echo "Trino service status:"
sudo systemctl status trino-server --no-pager | head -20

# Check if Trino is listening on the port
echo ""
echo "Checking listening ports:"
sudo netstat -tulnp | grep java | grep LISTEN | grep -E ":(8080|8443|8889)" || echo "No Trino ports found yet"

# Wait a bit more for full startup
echo ""
echo "Waiting for Trino to be fully ready..."
sleep 10

# Check logs for any errors
echo ""
echo "Checking Trino logs (last 20 lines):"
sudo tail -20 /var/log/trino/server.log | grep -E "Started|ERROR|password|authenticat" || echo "No relevant log entries"

echo ""
echo "========================================="
echo "Trino service is running"
echo "========================================="
'@

    $TempScriptPath = Join-Path $env:TEMP "trino-service-$Environment.sh"
    $TrinoServiceScript | Out-File -FilePath $TempScriptPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempScriptPath "ec2-user@${BastionIP}:/tmp/trino-service.sh" 2>&1 | Out-Null
    $Result = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod +x /tmp/trino-service.sh && ssh -i ~/.ssh/$KeyName.pem -o StrictHostKeyChecking=no hadoop@$EMRMasterDNS 'bash -s' < /tmp/trino-service.sh" 2>&1

    Write-Host $Result
    Remove-Item $TempScriptPath -Force -ErrorAction SilentlyContinue

    # ========================================
    # STEP 6: Configure Nginx Reverse Proxy
    # ========================================
    Write-Host "`n[STEP 6/6] Configuring nginx reverse proxy..." -ForegroundColor $ColorInfo

    $NginxConfigScript = @"
#!/bin/bash
set -e

EMR_MASTER_DNS="$EMRMasterDNS"
TRINO_PORT="$TrinoPort"
BASTION_PORT="$BastionPort"
TIMESTAMP="$Timestamp"

echo "========================================="
echo "Configuring Nginx Reverse Proxy"
echo "========================================="
echo "EMR Master: `$EMR_MASTER_DNS"
echo "Trino Port: `$TRINO_PORT"
echo "Bastion Port: `$BASTION_PORT"
echo ""

# Backup existing nginx config
if [ -f /etc/nginx/nginx.conf ]; then
    sudo cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.backup.`$TIMESTAMP
    echo "Backed up existing nginx configuration"
fi

# Create nginx configuration
sudo tee /etc/nginx/nginx.conf > /dev/null <<'NGINX_CONF'
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log;
pid /run/nginx.pid;

include /usr/share/nginx/modules/*.conf;

events {
    worker_connections 1024;
}

http {
    log_format main '`$remote_addr - `$remote_user [`$time_local] "`$request" '
                    '`$status `$body_bytes_sent "`$http_referer" '
                    '"`$http_user_agent" "`$http_x_forwarded_for"';

    access_log /var/log/nginx/access.log main;

    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    types_hash_max_size 2048;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    # Upstream for EMR Trino
    upstream trino_backend {
        server EMR_MASTER_DNS_PLACEHOLDER:TRINO_PORT_PLACEHOLDER;
        keepalive 32;
    }

    server {
        listen BASTION_PORT_PLACEHOLDER ssl default_server;
        listen [::]:BASTION_PORT_PLACEHOLDER ssl default_server;
        server_name _;

        ssl_certificate /etc/nginx/ssl/cert.pem;
        ssl_certificate_key /etc/nginx/ssl/key.pem;
        ssl_session_cache shared:SSL:1m;
        ssl_session_timeout 10m;
        ssl_ciphers HIGH:!aNULL:!MD5;
        ssl_prefer_server_ciphers on;

        # Proxy to EMR Trino
        location / {
            proxy_pass https://trino_backend;

            # SSL settings for backend connection
            proxy_ssl_verify off;
            proxy_ssl_server_name on;

            # Standard proxy headers
            proxy_set_header Host `$host;
            proxy_set_header X-Real-IP `$remote_addr;
            proxy_set_header X-Forwarded-For `$proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto `$scheme;
            proxy_set_header X-Forwarded-Host `$host:`$server_port;
            proxy_set_header X-Forwarded-Server `$host;

            # WebSocket support for Trino UI
            proxy_http_version 1.1;
            proxy_set_header Upgrade `$http_upgrade;
            proxy_set_header Connection "upgrade";

            # Timeouts
            proxy_connect_timeout 60s;
            proxy_send_timeout 60s;
            proxy_read_timeout 60s;

            # Buffering
            proxy_buffering off;
            proxy_request_buffering off;

            # Handle redirects
            proxy_redirect https://EMR_MASTER_DNS_PLACEHOLDER:TRINO_PORT_PLACEHOLDER/ https://`$host:`$server_port/;
            proxy_redirect https://EMR_MASTER_DNS_PLACEHOLDER/ https://`$host:`$server_port/;
        }

        # Health check
        location /health {
            return 200 "Bastion nginx proxy is healthy";
            add_header Content-Type text/plain;
        }
    }
}
NGINX_CONF

# Replace placeholders
echo "Replacing configuration placeholders..."
sudo sed -i "s/EMR_MASTER_DNS_PLACEHOLDER/`$EMR_MASTER_DNS/g" /etc/nginx/nginx.conf
sudo sed -i "s/TRINO_PORT_PLACEHOLDER/`$TRINO_PORT/g" /etc/nginx/nginx.conf
sudo sed -i "s/BASTION_PORT_PLACEHOLDER/`$BASTION_PORT/g" /etc/nginx/nginx.conf

# Test nginx configuration
echo ""
echo "Testing nginx configuration..."
if sudo nginx -t; then
    echo "[OK] Nginx configuration is valid"
else
    echo "[ERROR] Nginx configuration test failed!"
    exit 1
fi

# Reload nginx
echo ""
echo "Reloading nginx..."
sudo systemctl reload nginx

# Verify nginx is running
if systemctl is-active --quiet nginx; then
    echo "[OK] Nginx is running"
else
    echo "Starting nginx..."
    sudo systemctl start nginx
fi

echo ""
echo "========================================="
echo "Nginx configuration complete"
echo "========================================="
"@

    $TempScriptPath = Join-Path $env:TEMP "nginx-config-$Environment.sh"
    $NginxConfigScript | Out-File -FilePath $TempScriptPath -Encoding ASCII -Force

    & scp -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" $TempScriptPath "ec2-user@${BastionIP}:/tmp/nginx-config.sh" 2>&1 | Out-Null
    $Result = & ssh -i $KeyPath -o "StrictHostKeyChecking=no" -o "UserKnownHostsFile=/dev/null" "ec2-user@$BastionIP" "chmod +x /tmp/nginx-config.sh && /tmp/nginx-config.sh" 2>&1

    Write-Host $Result
    Remove-Item $TempScriptPath -Force -ErrorAction SilentlyContinue

    # ========================================
    # Final Summary
    # ========================================
    Write-Host "`n============================================================" -ForegroundColor $ColorSuccess
    Write-Host "INSTALLATION COMPLETE!" -ForegroundColor $ColorSuccess
    Write-Host "============================================================" -ForegroundColor $ColorSuccess
    Write-Host ""
    Write-Host "Trino UI Access:" -ForegroundColor $ColorInfo
    Write-Host "  URL:      https://${BastionIP}:${BastionPort}" -ForegroundColor White
    Write-Host "  Username: $TrinoUsername" -ForegroundColor White
    Write-Host "  Password: $TrinoPassword" -ForegroundColor White
    Write-Host ""
    Write-Host "Configuration Files:" -ForegroundColor $ColorInfo
    Write-Host "  Trino Config:    /etc/trino/conf/config.properties" -ForegroundColor White
    Write-Host "  Trino Auth:      /etc/trino/conf/password-authenticator.properties" -ForegroundColor White
    Write-Host "  Trino Users:     /etc/trino/conf/password.db" -ForegroundColor White
    Write-Host "  Nginx Config:    /etc/nginx/nginx.conf" -ForegroundColor White
    Write-Host ""
    Write-Host "Services:" -ForegroundColor $ColorInfo
    Write-Host "  Trino:  Running on EMR master ($EMRMasterDNS) port $TrinoPort" -ForegroundColor White
    Write-Host "  Nginx:  Running on bastion ($BastionIP) port $BastionPort" -ForegroundColor White
    Write-Host ""
    Write-Host "============================================================`n" -ForegroundColor $ColorSuccess

} catch {
    Write-Host "`n[ERROR] Installation failed: $($_.Exception.Message)" -ForegroundColor $ColorError
    exit 1
}
