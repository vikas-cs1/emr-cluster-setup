# Deployment Issues: Nginx and Trino Not Installing

## Root Causes Identified

### Issue 1: EMR 7.0.0 Uses "Presto" Not "Trino"

**Problem:**
- Your `terraform.tfvars` specifies: `emr_applications = ["Spark", "Trino", "Hadoop"]`
- EMR 7.x renamed Trino back to **"Presto"**
- AWS EMR doesn't recognize "Trino" as a valid application name in EMR 7.0.0
- This causes EMR to skip Trino/Presto installation entirely

**Evidence:**
```
EMR Release Label: emr-7.0.0
Applications Requested: ["Spark", "Trino", "Hadoop"]
Result: Trino NOT installed (invalid application name)
```

**Solution:**
Change application name from "Trino" to "Presto" in EMR 7.x, OR use EMR 6.15.0 which supports "Trino"

### Issue 2: Bastion Created Before EMR Master DNS Available

**Problem:**
- Terraform creates bastion and EMR cluster in parallel (no explicit depends_on)
- Bastion user-data runs immediately when instance starts
- At that time, EMR cluster is still provisioning
- `var.emr_master_private_dns` is empty/null in bastion user-data
- Nginx config gets created with empty proxy target: `proxy_pass http://:8080;` ← BROKEN!

**Evidence:**
From bastion user-data logs (line 71-83 in bastion/main.tf):
```bash
EMR_MASTER_DNS="${var.emr_master_private_dns}"  # This is EMPTY during initial boot

if [ -z "$EMR_MASTER_DNS" ]; then
    echo "ERROR: EMR_MASTER_DNS is not set!"
    exit 1  # User-data fails and never completes
fi
```

**Solution:**
- Add explicit dependency: bastion depends_on EMR cluster
- OR use dynamic nginx config that polls for EMR master DNS
- OR reconfigure nginx after EMR cluster is ready

### Issue 3: User-Data Only Runs Once

**Problem:**
- EC2 user-data script runs only on first boot
- If it fails or EMR DNS isn't available, it never runs again
- Even after EMR cluster is ready, bastion nginx stays broken
- No automatic retry or recovery mechanism

**Solution:**
- Add systemd service to dynamically update nginx config when EMR is ready
- OR use Terraform provisioners to configure nginx AFTER EMR is ready
- OR add retry logic in user-data with polling

---

## Quick Fixes (Choose One)

### Option 1: Use EMR 6.15.0 with Trino (Recommended for Stability)

Edit `/terraform/environments/dev/terraform.tfvars`:

```hcl
# Change FROM:
emr_release_label = "emr-7.0.0"
emr_applications  = ["Spark", "Trino", "Hadoop"]

# Change TO:
emr_release_label = "emr-6.15.0"  # Stable version with Trino support
emr_applications  = ["Spark", "Trino", "Hadoop", "Hive"]
```

**Pros:**
- EMR 6.15.0 is stable and well-tested
- "Trino" application name works correctly
- Better community support and documentation

**Cons:**
- Not the latest EMR version (7.0 is newer)
- Slightly older Spark version (3.4 vs 3.5)

### Option 2: Use EMR 7.0.0 with Presto

Edit `/terraform/environments/dev/terraform.tfvars`:

```hcl
# Change FROM:
emr_release_label = "emr-7.0.0"
emr_applications  = ["Spark", "Trino", "Hadoop"]

# Change TO:
emr_release_label = "emr-7.0.0"
emr_applications  = ["Spark", "Presto", "Hadoop"]  # Note: Presto not Trino
```

**Pros:**
- Latest EMR version with Spark 3.5
- Presto is just a renamed Trino (same engine)

**Cons:**
- EMR 7.x is newer and may have fewer guides/examples
- Application name changed from "Trino" to "Presto" (confusing)

### Option 3: Fix Bastion Dependency (Required Regardless of EMR Version)

Edit `/terraform/main.tf` to add proper dependency:

```hcl
module "bastion" {
  source = "./modules/bastion"
  count  = module.feature_flags.enable_bastion ? 1 : 0

  # Add this line:
  depends_on = [module.emr]  # ← Ensure EMR is created first

  # ... rest of configuration
}
```

**This ensures:**
- EMR cluster is created and WAITING before bastion starts
- EMR master DNS is available when bastion user-data runs
- Nginx config gets correct proxy target

---

## Comprehensive Fix (Recommended)

Apply ALL of these changes for a robust solution:

### Step 1: Update Terraform Configuration

**File:** `/terraform/environments/dev/terraform.tfvars`

```hcl
# Use stable EMR version with Trino
emr_release_label = "emr-6.15.0"
emr_applications  = ["Spark", "Trino", "Hadoop", "Hive"]
```

### Step 2: Fix Bastion Dependency

**File:** `/terraform/main.tf`

Find the bastion module declaration (around line 195) and add `depends_on`:

```hcl
module "bastion" {
  source = "./modules/bastion"
  count  = module.feature_flags.enable_bastion ? 1 : 0

  depends_on = [module.emr]  # Wait for EMR to be ready

  name_prefix          = local.name_prefix
  vpc_id               = module.vpc.vpc_id
  public_subnet_id     = module.vpc.public_subnets[0]
  key_name             = var.key_pair_name
  emr_master_private_dns = module.emr.master_private_dns
  allowed_cidr_blocks  = var.allowed_ssh_cidr_blocks

  tags = local.common_tags
}
```

### Step 3: Add Dynamic Nginx Configuration

Create a systemd service that updates nginx config when EMR is ready.

**File:** `/terraform/modules/bastion/main.tf`

Add this to the user_data script (after line 262, before EOF):

```bash
              # Create systemd service to update nginx config when EMR is ready
              cat > /etc/systemd/system/nginx-emr-config.service <<'SYSTEMD_SERVICE'
[Unit]
Description=Configure Nginx for EMR Trino Proxy
After=network.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/configure-nginx-emr.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SYSTEMD_SERVICE

              # Create configuration script
              cat > /usr/local/bin/configure-nginx-emr.sh <<'CONFIG_SCRIPT'
#!/bin/bash
# This script polls for EMR master DNS and updates nginx config

MAX_RETRIES=30
RETRY_DELAY=10

for ((i=1; i<=MAX_RETRIES; i++)); do
    EMR_MASTER_DNS="${var.emr_master_private_dns}"

    if [ -n "$EMR_MASTER_DNS" ] && [ "$EMR_MASTER_DNS" != "" ]; then
        echo "EMR Master DNS found: $EMR_MASTER_DNS"

        # Update nginx config with actual EMR master DNS
        sed -i "s|proxy_pass http://.*:8080;|proxy_pass http://$EMR_MASTER_DNS:8080;|g" /etc/nginx/nginx.conf

        # Test and reload nginx
        if nginx -t; then
            systemctl reload nginx
            echo "Nginx configured successfully for EMR: $EMR_MASTER_DNS"
            exit 0
        fi
    fi

    echo "Attempt $i/$MAX_RETRIES: Waiting for EMR master DNS..."
    sleep $RETRY_DELAY
done

echo "ERROR: EMR master DNS not available after $MAX_RETRIES attempts"
exit 1
CONFIG_SCRIPT

              chmod +x /usr/local/bin/configure-nginx-emr.sh

              # Enable and start the service
              systemctl daemon-reload
              systemctl enable nginx-emr-config.service
              systemctl start nginx-emr-config.service

              # Mark completion
              echo "BASTION_CONFIGURED_SUCCESSFULLY" > /var/log/bastion-setup-complete
              echo "Configuration completed at: $(date)" >> /var/log/bastion-setup-complete
              EOF
```

### Step 4: Redeploy

```powershell
# Clean up existing deployment
.\bin\cleanup.ps1 -Environment dev

# Redeploy with fixes
.\bin\deploy.ps1 -Environment dev
```

---

## Manual Fix for Existing Deployment

If you don't want to redeploy, manually fix the existing instances:

### Fix Nginx on Bastion

```bash
# SSH to bastion
ssh -i keys/ambari-emr-dev-key.pem ec2-user@<BASTION_PUBLIC_IP>

# Get EMR master private DNS from AWS console or:
EMR_MASTER_DNS=$(aws emr describe-cluster --cluster-id <CLUSTER_ID> --query 'Cluster.MasterPublicDnsName' --output text | sed 's/ec2/ip/' | sed 's/\.compute\./-/')

# Install nginx if not installed
sudo amazon-linux-extras install -y nginx1

# Create nginx config
sudo tee /etc/nginx/nginx.conf > /dev/null <<'EOF'
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log;

events {
    worker_connections 1024;
}

http {
    server {
        listen 8443 ssl;

        ssl_certificate /etc/nginx/ssl/cert.pem;
        ssl_certificate_key /etc/nginx/ssl/key.pem;

        location / {
            proxy_pass http://YOUR_EMR_MASTER_DNS:8080;  # ← Replace this
            proxy_set_header Host $host;
        }
    }
}
EOF

# Generate SSL cert
sudo mkdir -p /etc/nginx/ssl
sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/nginx/ssl/key.pem \
  -out /etc/nginx/ssl/cert.pem \
  -subj "/CN=bastion"

# Start nginx
sudo systemctl enable nginx
sudo systemctl start nginx
```

### Verify Trino/Presto on EMR

```bash
# SSH to EMR master via bastion
ssh -i ~/.ssh/ambari-emr-dev-key.pem hadoop@<EMR_MASTER_PRIVATE_DNS>

# Check if Trino/Presto is running
ps aux | grep -i trino
ps aux | grep -i presto

# Check which applications are installed
ls /usr/lib/

# If Presto is installed but not running
sudo systemctl status presto-server
sudo systemctl start presto-server
```

---

## Verification After Fix

After redeployment or manual fix:

### 1. Verify Bastion Nginx

```powershell
# From your local machine
curl -k https://<BASTION_PUBLIC_IP>:8443/health

# Should return: "Bastion nginx proxy is healthy"
```

### 2. Verify Trino/Presto UI

```powershell
# Open in browser
https://<BASTION_PUBLIC_IP>:8443/ui/

# Should show Trino/Presto web UI
```

### 3. Verify SSH Access

```powershell
# SSH to bastion
ssh -i keys/ambari-emr-dev-key.pem ec2-user@<BASTION_PUBLIC_IP>

# From bastion, SSH to EMR
ssh hadoop@<EMR_MASTER_PRIVATE_DNS>

# On EMR master, verify Trino/Presto
presto-cli --execute "SHOW CATALOGS;"
```

---

## Why These Issues Occurred

1. **EMR Version Mismatch**: Documentation often refers to "Trino" but EMR 7.x uses "Presto"
2. **Terraform Parallelism**: Resources created concurrently without proper dependencies
3. **User-Data Limitations**: Runs once at boot, no retry mechanism
4. **DNS Timing**: EMR takes 10-15 minutes to provision, bastion starts immediately

---

## Prevention for Future Deployments

Add these checks to your deploy script or CI/CD pipeline:

```powershell
# Verify EMR applications match the release version
if ($EMRVersion -ge 7.0 -and $Applications -contains "Trino") {
    Write-Warning "EMR 7.x uses 'Presto' not 'Trino'. Please update applications list."
    exit 1
}

# Verify bastion dependencies
if (!(Get-Content terraform/main.tf | Select-String "depends_on.*emr")) {
    Write-Warning "Bastion module should depend on EMR module"
}
```

---

## Related Issues

- [AWS EMR 7.0 Release Notes](https://docs.aws.amazon.com/emr/latest/ReleaseGuide/emr-700-release.html)
- [Trino vs Presto Naming in EMR](https://docs.aws.amazon.com/emr/latest/ReleaseGuide/emr-presto.html)
- [Terraform depends_on Documentation](https://www.terraform.io/language/meta-arguments/depends_on)
