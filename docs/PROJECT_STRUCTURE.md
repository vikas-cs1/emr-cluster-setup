# Project Structure

This document describes the reorganized project structure for multi-environment deployment.

## Overview

The project now supports both **dev** and **prod** environments using the same core scripts with environment-specific configurations. This approach ensures consistency while allowing environment-specific customizations.

## Directory Structure

```
ambari_emr_infra/
├── setup.ps1                  # Main setup wrapper (NEW)
├── deploy.ps1                 # Main deployment wrapper (NEW) 
├── cleanup.ps1                # Main cleanup wrapper (NEW)
├── setup-cleanup.ps1          # Setup resources cleanup wrapper (NEW)
├── scripts/
│   ├── core/                  # Core scripts (environment-agnostic)
│   │   ├── setup.ps1          # Core setup logic
│   │   ├── deploy.ps1         # Core deployment logic  
│   │   ├── cleanup.ps1        # Core cleanup logic
│   │   ├── setup-cleanup.ps1  # Core setup resources cleanup
│   │   ├── ambari-setup-cleanup.ps1
│   │   ├── recreate-bastion.ps1
│   │   ├── fix-pem-key.ps1
│   │   ├── analyze-emr-logs.sh
│   │   └── create-clean-script.sh
│   ├── environments/
│   │   ├── dev/
│   │   │   └── config.ps1     # Dev environment config
│   │   └── prod/
│   │       └── config.ps1     # Prod environment config
│   ├── bootstrap/             # Existing bootstrap scripts
│   ├── deployment/            # Existing deployment utilities
│   └── maintenance/           # Existing maintenance scripts
├── terraform/                 # Terraform infrastructure code
├── configs/                   # Configuration files
├── docs/                      # Documentation
├── logs/                      # Deployment logs
└── ...
```

## Usage

### Environment-Specific Commands

All operations now require specifying the target environment:

#### Setup (Create IAM user, policy, key pair)
```powershell
# Dev environment
.\setup.ps1 -Environment dev

# Prod environment  
.\setup.ps1 -Environment prod

# With custom username
.\setup.ps1 -Environment dev -Username "my-custom-user"

# Help
.\setup.ps1 -Help
```

#### Deployment
```powershell
# Deploy to dev
.\deploy.ps1 -Environment dev

# Deploy to prod (requires confirmation)
.\deploy.ps1 -Environment prod

# Plan only (no changes)
.\deploy.ps1 -Environment dev -PlanOnly

# Auto-approve (no prompts)
.\deploy.ps1 -Environment dev -AutoApprove

# Help
.\deploy.ps1 -Help
```

#### Cleanup (Infrastructure)
```powershell
# Cleanup dev (with confirmation)
.\cleanup.ps1 -Environment dev

# Dry run (show what would be deleted)
.\cleanup.ps1 -Environment dev -DryRun

# Force cleanup (no prompts) - DANGEROUS!
.\cleanup.ps1 -Environment dev -Force

# Cleanup prod (requires special confirmation)
.\cleanup.ps1 -Environment prod

# Help
.\cleanup.ps1 -Help
```

#### Setup Cleanup (Setup Resources Only)
```powershell
# Clean setup resources for dev
.\setup-cleanup.ps1 -Environment dev

# Dry run (show what would be deleted)
.\setup-cleanup.ps1 -Environment dev -DryRun

# Force cleanup (no prompts) - DANGEROUS!
.\setup-cleanup.ps1 -Environment dev -Force

# Cleanup prod setup (requires special confirmation)
.\setup-cleanup.ps1 -Environment prod

# Help
.\setup-cleanup.ps1 -Help
```

## Environment Configurations

### Dev Environment (`scripts/environments/dev/config.ps1`)
- **Purpose**: Development, testing, experimentation
- **Instance Types**: Smaller (m5.large/xlarge) 
- **Instance Counts**: 2 core nodes, 0 task nodes
- **Features**: Spot instances enabled, auto-shutdown enabled
- **Resource Names**: `*-dev-*` (e.g., `ambari-emr-dev-key`)
- **Tags**: `Environment=dev`, `AutoShutdown=enabled`

### Prod Environment (`scripts/environments/prod/config.ps1`)  
- **Purpose**: Production workloads
- **Instance Types**: Larger (m5.xlarge/2xlarge)
- **Instance Counts**: 3 core nodes, 2 task nodes
- **Features**: On-demand instances, auto-scaling enabled
- **Resource Names**: `*-prod-*` (e.g., `ambari-emr-prod-key`)
- **Tags**: `Environment=prod`, `BackupRequired=daily`

## Cleanup Scripts Explained

### Two Types of Cleanup:

#### 1. **Infrastructure Cleanup** (`cleanup.ps1`)
- Removes resources created by `deploy.ps1`
- **Includes**: EMR clusters, VPC, S3 buckets, RDS, ECS services
- **Preserves**: IAM users, policies, EC2 key pairs created by setup.ps1
- **Use when**: You want to tear down deployment but keep setup for redeployment

#### 2. **Setup Resources Cleanup** (`setup-cleanup.ps1`)  
- Removes resources created by `setup.ps1`
- **Includes**: IAM users, IAM policies, EC2 key pairs, local PEM files
- **Does NOT touch**: Infrastructure resources (EMR, VPC, etc.)
- **Use when**: You want to completely start over or switch AWS accounts

### Typical Workflow:
```powershell
# Full cleanup (run both):
.\cleanup.ps1 -Environment dev          # Remove infrastructure
.\setup-cleanup.ps1 -Environment dev    # Remove setup resources

# Or just infrastructure cleanup to redeploy:
.\cleanup.ps1 -Environment dev          # Keep setup, just redeploy
```

## Key Features

### 1. **Environment Isolation**
- Separate AWS resources for each environment
- Different S3 buckets, key pairs, and instance configurations
- Separate Terraform state files

### 2. **Safety Controls**
- **Dev**: Standard confirmation prompts
- **Prod**: Enhanced confirmation requirements
  - Cleanup requires typing "DELETE PRODUCTION"
  - Deploy shows detailed impact before proceeding

### 3. **Flexible Configuration**
Each environment config includes:
- AWS settings (region, account)
- Resource naming patterns  
- Instance types and counts
- Feature flags (Hive, Bastion, AutoScaling)
- Network configuration
- Tagging strategy

### 4. **Consistent Interface**
- Same commands work for both environments
- Environment-specific behavior through configuration
- Comprehensive help for all scripts

## Migration from Old Structure

### Old Commands → New Commands
```powershell
# OLD: Direct script execution
.\ambari-emr-setup-configure.ps1     →  .\setup.ps1 -Environment dev
.\ambari-emr-deploy.ps1              →  .\deploy.ps1 -Environment dev  
.\ambari-purge-clean.ps1             →  .\cleanup.ps1 -Environment dev
.\ambari-setup-cleanup.ps1           →  .\setup-cleanup.ps1 -Environment dev

# NEW: Environment-aware execution with additional features
.\setup.ps1 -Environment dev         # Setup with dev config
.\setup-cleanup.ps1 -Environment dev # NEW: Clean only setup resources
.\deploy.ps1 -Environment dev        # Deploy with dev config
.\cleanup.ps1 -Environment dev       # Clean only infrastructure
```

### File Locations
```
OLD LOCATION                    →  NEW LOCATION
ambari-emr-setup-configure.ps1  →  scripts/core/setup.ps1
ambari-emr-deploy.ps1          →  scripts/core/deploy.ps1
ambari-purge-clean.ps1         →  scripts/core/cleanup.ps1
(various utility scripts)       →  scripts/core/
```

## Benefits

1. **Environment Safety**: Impossible to accidentally deploy to wrong environment
2. **Consistency**: Same deployment process across all environments  
3. **Flexibility**: Easy to add new environments or modify existing ones
4. **Maintainability**: Single codebase with configuration-driven behavior
5. **Documentation**: Built-in help for all operations
6. **Safety**: Enhanced safeguards for production operations

## Adding New Environments

To add a new environment (e.g., "staging"):

1. Create `scripts/environments/staging/config.ps1`
2. Copy from existing config and modify as needed
3. Update wrapper scripts to include "staging" in `ValidateSet`
4. Create corresponding Terraform tfvars if needed

The core scripts require no changes to support new environments.