# AWS Secrets Manager Force Cleanup

## Why This Script Exists

### The Problem

AWS Secrets Manager has a **recovery window** (7-30 days by default) before secrets are permanently deleted. This means:

1. When you run `terraform destroy`, secrets are marked for deletion but not actually deleted
2. The secret name is reserved during the recovery period
3. When you try to redeploy, Terraform fails with:
   ```
   Error: Secret with name 'iceberg-data-migration-dev-snowflake-credentials' already exists
   ```
4. You must wait 7-30 days OR manually force-delete the secrets

### The Solution

The `force-delete-secrets.ps1` script **immediately deletes secrets** using AWS's `--force-delete-without-recovery` option, bypassing the waiting period.

---

## When to Use This Script

Use this script when:

✅ You need to immediately redeploy after cleanup
✅ Secrets are stuck in "scheduled for deletion" state
✅ Terraform deployment fails due to existing secret names
✅ You want to completely clean up secrets without waiting 7-30 days

**Do NOT use this script if:**
❌ You might need to recover the secrets later (they cannot be restored!)
❌ You're in production and need the safety of the recovery window

---

## Usage

### Basic Usage

```powershell
# Force delete all project secrets
.\bin\force-delete-secrets.ps1 -Environment dev
```

### Dry Run (Recommended First)

```powershell
# See what would be deleted without actually deleting
.\bin\force-delete-secrets.ps1 -Environment dev -DryRun
```

### Production Environment

```powershell
# Force delete production secrets (BE CAREFUL!)
.\bin\force-delete-secrets.ps1 -Environment prod
```

### Get Help

```powershell
.\bin\force-delete-secrets.ps1 -Help
```

---

## What Gets Deleted

The script searches for and deletes secrets with these patterns in their names:

- `iceberg` - Iceberg project secrets
- `hive` - Hive Metastore credentials
- `data-migration` - Data migration credentials
- `snowflake` - Snowflake connection credentials
- `polaris` - Polaris catalog credentials
- `ldap` - LDAP authentication credentials

### Example Secrets That Will Be Deleted:

```
iceberg-data-migration-dev-snowflake-credentials
iceberg-data-migration-dev-polaris-credentials
iceberg-data-migration-dev-ldap-credentials
iceberg-data-migration-dev-hive-credentials
```

---

## How It Works

### Step 1: Find Secrets in Deletion Queue

```powershell
aws secretsmanager list-secrets --include-planned-deletion
```

Finds secrets that are scheduled for deletion (in the 7-30 day recovery window)

### Step 2: Restore and Force Delete

For each secret in deletion queue:

```powershell
# Restore from deletion queue
aws secretsmanager restore-secret --secret-id <secret-name>

# Immediately force delete without recovery
aws secretsmanager delete-secret --secret-id <secret-name> --force-delete-without-recovery
```

### Step 3: Delete Active Secrets

For each active secret:

```powershell
# Force delete without recovery window
aws secretsmanager delete-secret --secret-id <secret-name> --force-delete-without-recovery
```

### Step 4: Verify

```powershell
# Check if any secrets remain
aws secretsmanager list-secrets --include-planned-deletion
```

---

## Output Example

```
============================================================
FORCE DELETE AWS SECRETS MANAGER SECRETS
============================================================

Environment: dev
Region: ap-southeast-1

[OK] AWS Account: 123456789012

============================================================
STEP 1: Find Secrets Scheduled for Deletion
============================================================

Searching for secrets in deletion queue...
Found 2 secret(s) scheduled for deletion:

  Processing: iceberg-data-migration-dev-snowflake-credentials
    Secret is scheduled for deletion on: 2025-10-10T12:00:00Z
    Attempting to restore and force delete...
    [OK] Secret restored from deletion queue
    Force deleting without recovery window...
    [OK] Secret permanently deleted

  Processing: iceberg-data-migration-dev-hive-credentials
    Secret is scheduled for deletion on: 2025-10-10T12:00:00Z
    Attempting to restore and force delete...
    [OK] Secret restored from deletion queue
    Force deleting without recovery window...
    [OK] Secret permanently deleted

============================================================
STEP 2: Find and Delete Active Secrets
============================================================

Searching for active project secrets...
[OK] No active secrets found

============================================================
STEP 3: Verify Cleanup
============================================================

Verifying all secrets are deleted...
[OK] All project secrets have been permanently deleted

============================================================
CLEANUP SUMMARY
============================================================

FORCE DELETE COMPLETED

Deleted:
  - 2 secret(s) from deletion queue
  - 0 active secret(s)

All secrets have been permanently deleted without recovery window.
You can now redeploy with the same secret names immediately.

IMPORTANT NOTES:
  - Secrets were deleted using --force-delete-without-recovery
  - No 7-30 day recovery window applies
  - Secrets CANNOT be recovered after this operation
  - This allows immediate redeployment without naming conflicts
```

---

## Integration with Other Scripts

### 1. Standalone Usage

Use when you only need to clean up secrets:

```powershell
.\bin\force-delete-secrets.ps1 -Environment dev
```

### 2. Already Integrated in `cleanup.ps1`

The full cleanup script (`scripts/core/cleanup.ps1`) **already includes** secrets force-deletion:

```powershell
.\bin\cleanup.ps1 -Environment dev
```

This runs:
1. Terraform destroy
2. **Secrets Manager force cleanup** ← Included!
3. Manual resource cleanup (S3, VPC, etc.)

So you typically **don't need to run force-delete-secrets.ps1 separately** unless:
- You only want to clean secrets (not full cleanup)
- The cleanup script failed but you still need to remove secrets
- You're troubleshooting secret deletion issues

---

## Common Scenarios

### Scenario 1: Terraform Deploy Fails with "Secret Already Exists"

**Problem:**
```
Error creating Secrets Manager Secret: ResourceExistsException:
A resource with the ID you requested already exists.
```

**Solution:**
```powershell
# Force delete the conflicting secret
.\bin\force-delete-secrets.ps1 -Environment dev

# Then redeploy
.\bin\deploy.ps1 -Environment dev
```

### Scenario 2: Secrets Stuck in Deletion Queue

**Problem:**
- You ran cleanup but secrets are still showing in AWS Console
- They're marked as "Scheduled for deletion"

**Solution:**
```powershell
# Check what's in the queue
.\bin\force-delete-secrets.ps1 -Environment dev -DryRun

# Force delete immediately
.\bin\force-delete-secrets.ps1 -Environment dev
```

### Scenario 3: Quick Development Iterations

**Problem:**
- You want to test deploy/destroy cycles quickly
- Don't want to wait 7 days between iterations

**Solution:**
```powershell
# Deploy
.\bin\deploy.ps1 -Environment dev

# Test your changes

# Cleanup including secrets
.\bin\cleanup.ps1 -Environment dev

# The cleanup script automatically force-deletes secrets
# You can immediately redeploy

# Deploy again
.\bin\deploy.ps1 -Environment dev
```

---

## Safety Considerations

### ⚠️ WARNING: No Recovery Possible

When you force-delete secrets:
- **Credentials are permanently lost**
- **Cannot be recovered** (even AWS support cannot help)
- **No "undo" operation exists**

### Best Practices

1. **Always run with -DryRun first:**
   ```powershell
   .\bin\force-delete-secrets.ps1 -Environment dev -DryRun
   ```

2. **Backup credentials before deleting:**
   - Export secrets to a secure location
   - Keep copies in your password manager
   - Document credential values in your secrets.tfvars (encrypted)

3. **Use cautiously in production:**
   - Consider keeping the 7-day recovery window in prod
   - Only force-delete in emergencies
   - Have credential recovery procedures in place

4. **Verify before proceeding:**
   - Check which secrets will be deleted
   - Confirm you have backups
   - Ensure no other systems depend on these secrets

---

## Troubleshooting

### Issue: "Access Denied" Error

**Error:**
```
User is not authorized to perform: secretsmanager:DeleteSecret
```

**Solution:**
Your AWS user/role needs the `secretsmanager:*` permission. Check:
1. IAM policy has `secretsmanager:DeleteSecret`
2. IAM policy has `secretsmanager:RestoreSecret`
3. No SCPs (Service Control Policies) blocking the action

### Issue: Secret Won't Delete

**Error:**
```
Failed to delete secret
```

**Possible Causes:**
1. Secret is still in use by a resource (Lambda, ECS, etc.)
2. Another process is accessing the secret
3. AWS eventual consistency delay

**Solution:**
```powershell
# Wait a few seconds and retry
Start-Sleep -Seconds 10
.\bin\force-delete-secrets.ps1 -Environment dev

# If still failing, check what's using it:
aws secretsmanager describe-secret --secret-id <secret-name>
```

### Issue: Script Shows 0 Secrets Found

**Possible Causes:**
1. Secrets already deleted
2. Wrong region
3. Different naming pattern

**Solution:**
```powershell
# List ALL secrets in the region
aws secretsmanager list-secrets --region ap-southeast-1

# Check if secrets exist with different names
aws secretsmanager list-secrets --query "SecretList[].Name" --output table
```

---

## Comparison: Terraform vs Force Delete

| Aspect | Terraform Destroy | Force Delete Script |
|--------|------------------|-------------------|
| **Recovery Window** | 7-30 days | None (immediate) |
| **Redeployment** | Must wait or manually delete | Can redeploy immediately |
| **Safety** | Can recover if mistake | No recovery possible |
| **Speed** | Slow (marks for deletion) | Fast (immediate deletion) |
| **Use Case** | Production safety | Development iterations |

---

## AWS CLI Reference

The script uses these AWS CLI commands:

```powershell
# List all secrets
aws secretsmanager list-secrets

# List secrets including those scheduled for deletion
aws secretsmanager list-secrets --include-planned-deletion

# Describe a specific secret
aws secretsmanager describe-secret --secret-id <name>

# Restore a secret from deletion queue
aws secretsmanager restore-secret --secret-id <name>

# Force delete without recovery
aws secretsmanager delete-secret --secret-id <name> --force-delete-without-recovery

# Delete with recovery window (default 30 days)
aws secretsmanager delete-secret --secret-id <name> --recovery-window-in-days 7
```

---

## Related Documentation

- [AWS Secrets Manager Deletion](https://docs.aws.amazon.com/secretsmanager/latest/userguide/manage_delete-secret.html)
- [Cleanup Script Documentation](./cleanup_script.md)
- [Deployment Guide](./DEPLOYMENT_GUIDE.md)
- [Terraform Credentials Module](../terraform/modules/credentials-manager/README.md)

---

## Questions?

If you encounter issues with secrets cleanup:

1. Run with `-DryRun` to see what would be deleted
2. Check the [Troubleshooting](#troubleshooting) section
3. Review AWS CloudTrail logs for secretsmanager API calls
4. Verify IAM permissions for your AWS user/role
