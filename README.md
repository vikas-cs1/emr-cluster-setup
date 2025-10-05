# Ambari EMR Infrastructure for Iceberg Data Migration

Production-grade AWS infrastructure solution for migrating data from legacy Hadoop/Ambari systems to modern Apache Iceberg-based data lakes using AWS EMR.

---

## Project Overview

This project provides a **comprehensive, automated deployment framework** designed to facilitate:

1. **Data Migration**: Migrate data from external warehouses (Snowflake, legacy Hadoop/Hive) to Apache Iceberg tables
2. **Iceberg Table Maintenance**: Perform optimization, compaction, snapshot management, and file cleanup
3. **Multi-Catalog Data Processing**: Enable progressive adoption of different catalog systems (AWS Glue → Hive → Polaris)

---

## Technical Architecture

### Infrastructure Components

**Network Layer**
- VPC with configurable multi-AZ deployment (2-3 availability zones)
- Public and private subnets for security isolation
- NAT Gateways for outbound internet access from private subnets
- VPC endpoints for direct S3 and DynamoDB access

**Compute Layer**
- **EMR Cluster** running EMR 7.0.0 (Spark 3.5, Trino, Hadoop)
  - Master node (m5.xlarge) for cluster coordination
  - Core nodes (2+ m5.xlarge) for stable data processing
  - Auto-scaling task nodes (0-50 m5.large) for variable workloads
- **Bastion Host** with nginx reverse proxy for secure external access to Trino UI
- **ECS Fargate** service running external Hive Metastore (optional)
  - Containerized Hive Metastore 3.1.3
  - Application Load Balancer for high availability
  - RDS PostgreSQL 15.7 backend for metadata storage

**Storage Layer**
- S3 bucket with versioning and encryption for:
  - Iceberg table data (`/warehouse/`)
  - Bootstrap scripts (`/bootstrap/`, `/scripts/`)
  - EMR and application logs (`/logs/`, `/emr-logs/`)
- EBS volumes (gp3) for local cluster storage

**Security Layer**
- IAM roles with least-privilege access
- Security groups with fine-grained network controls
- AWS Secrets Manager for credential management
- Secure SSH key management with proper Windows permissions

---

## Key Features

### 1. Environment-Based Deployment

The infrastructure uses **environment-specific configurations** (dev/prod) with wrapper scripts:

**Available Environments:**
- **dev**: Development environment with cost optimization, smaller instances
- **prod**: Production environment with enhanced reliability, larger instances

**Wrapper Scripts:**
- `bin/setup.ps1 -Environment dev|prod` - Setup IAM users, S3 buckets, EC2 key pairs
- `bin/deploy.ps1 -Environment dev|prod` - Deploy infrastructure
- `bin/cleanup.ps1 -Environment dev|prod` - Complete resource cleanup
- `bin/setup-cleanup.ps1 -Environment dev|prod` - Remove setup resources only

### 2. Enhanced Deployment Features

**Optimized Progress Tracking:**
- Phase-based EMR deployment progress with time estimates
- Real-time resource creation tracking
- Human-readable descriptions (e.g., "Provisioning EMR instances [Est: 3-5 min]")
- Clear indication of what's happening during long-running operations

**Automatic Conflict Resolution:**
- Intelligent detection of existing resources
- Automatic import of conflicting IAM roles and policies
- Seamless recovery from partial deployments
- No manual intervention required for common conflicts

**Secure Key Management:**
- PEM keys created with proper format for SSH compatibility
- Windows-compatible permission management (FullControl for owner only)
- Inheritance disabled to prevent permission reset
- Automatic validation with ssh-keygen

### 3. Fast and Reliable Cleanup

**Optimized Cleanup Process:**
- **80% faster security group cleanup** with parallel batch operations
- Always runs VPC/network cleanup regardless of Terraform state
- Multiple fallback methods for VPC discovery (Project tag → Name pattern → Environment tag)
- Reduced wait times (90 seconds saved per cleanup)
- Default IAM resource cleanup (no user prompts)

**Cleanup Features:**
- Comprehensive orphaned resource detection
- Parallel processing for independent operations
- Clear phase-based progress indicators
- Force-delete for stuck resources (Secrets Manager, DB subnet groups)

### 4. Data Migration Capabilities

**Supported Source Systems:**
- Snowflake databases
- Traditional Hive/Hadoop systems
- S3 data lakes
- Any JDBC-compatible database

**Target Format:**
- Apache Iceberg tables (primary)
- Stored in AWS Glue Data Catalog
- Parquet file format with compression

**Migration Tools:**
- Spark-based Python toolkit (`iceberg-maintenance-toolkit.py`)
- Trino SQL-based migrations
- Helper CLI commands for common operations

### 5. Iceberg Maintenance Toolkit

A comprehensive Python toolkit that provides:
- **Table Optimization**: Rewrite small files, compact data
- **Snapshot Management**: Expire old snapshots, manage history
- **Orphan File Cleanup**: Remove unused data files
- **Performance Analysis**: File size distribution, partition statistics
- **Schema Evolution**: Manage column additions/changes

### 6. Multi-Catalog Support

Enables querying across multiple data sources:
- **AWS Glue**: Primary cloud-native catalog
- **Hive Metastore**: Legacy compatibility (ECS-based)
- **Polaris**: Universal governance catalog
- **Snowflake**: Direct warehouse access
- **Memory**: Temporary in-memory tables

---

## Quick Start

### Prerequisites
- AWS CLI configured with appropriate credentials
- PowerShell 7+ (for Windows scripts)
- Terraform >= 1.0

### Complete Deployment Workflow

#### Step 1: Setup (One-time)
```powershell
# Create IAM user, S3 bucket, and EC2 key pair
.\bin\setup.ps1 -Environment dev

# Optional: Copy PEM key to .ssh folder when prompted
# PEM file will have correct format and permissions automatically
```

#### Step 2: Deploy Infrastructure
```powershell
# Deploy EMR cluster and all infrastructure
.\bin\deploy.ps1 -Environment dev

# Or with options:
.\bin\deploy.ps1 -Environment dev -PlanOnly        # Preview changes
.\bin\deploy.ps1 -Environment prod -AutoApprove    # Skip confirmations
```

#### Step 3: Access the Cluster
After deployment (20-30 minutes), access via:
- **Trino UI (Public)**: `https://<bastion-ip>:8443` (via nginx proxy)
- **SSH to Bastion**: `ssh -i keys/ambari-emr-dev-key.pem ec2-user@<bastion-ip>`
- **SSH to EMR Master**: From bastion: `ssh hadoop@<master-private-dns>`

#### Step 4: Cleanup (When Done)
```powershell
# Complete cleanup - removes ALL resources including IAM
.\bin\cleanup.ps1 -Environment dev

# Or cleanup only setup resources (keeps deployment)
.\bin\setup-cleanup.ps1 -Environment dev
```

---

## Project Structure

```
ambari_emr_infra/
├── bin/                          # Environment wrapper scripts (NEW)
│   ├── setup.ps1                 # Setup IAM, S3, key pairs
│   ├── deploy.ps1                # Deploy infrastructure
│   ├── cleanup.ps1               # Complete resource cleanup
│   └── setup-cleanup.ps1         # Setup resource cleanup only
├── terraform/                    # Infrastructure as Code
│   ├── main.tf                   # Root module
│   ├── variables.tf              # Configuration variables
│   ├── outputs.tf                # Output values
│   ├── environments/             # Environment-specific configs
│   │   ├── dev/                  # Development configuration
│   │   └── prod/                 # Production configuration
│   └── modules/
│       ├── vpc/                  # Network infrastructure
│       ├── security/             # Security groups
│       ├── iam/                  # IAM roles and policies
│       ├── s3/                   # S3 buckets
│       ├── bastion/              # Bastion host with nginx
│       ├── ecs-hive/             # External Hive Metastore
│       ├── emr-data-migration/   # EMR cluster configuration
│       ├── credentials-manager/  # Secrets management
│       └── feature-flags/        # Progressive deployment flags
├── scripts/                      # Core implementation scripts
│   ├── core/                     # Core script implementations
│   │   ├── setup.ps1             # Core setup logic
│   │   ├── deploy.ps1            # Core deployment logic (OPTIMIZED)
│   │   ├── cleanup.ps1           # Core cleanup logic (OPTIMIZED)
│   │   └── setup-cleanup.ps1    # Core setup cleanup logic
│   ├── environments/             # Environment configurations
│   │   ├── dev/                  # Dev config loader
│   │   └── prod/                 # Prod config loader
│   ├── bootstrap/                # EMR bootstrap scripts
│   │   ├── bootstrap.sh
│   │   └── bootstrap-minimal.sh
│   └── maintenance/              # Operational scripts
├── configs/                      # Application configurations
├── keys/                         # SSH keys (secured with proper permissions)
├── logs/                         # Deployment and operation logs
├── temp/                         # Temporary files
├── secrets/                      # Credential storage
└── docs/                         # Comprehensive documentation
```

---

## Deployment Automation

### Primary Deployment Scripts

**1. Setup Script (`bin/setup.ps1`)**
- Creates IAM user with required permissions
- Creates S3 bucket with versioning, encryption, lifecycle policies
- Generates EC2 key pair with proper PEM format
- Sets secure Windows permissions on PEM files
- Validates all resources before proceeding
- Timeline: 2-5 minutes

**2. Deployment Script (`bin/deploy.ps1`) - OPTIMIZED**
- Pre-deployment validation (S3 bucket, EC2 key pair, PEM format)
- Automatic PEM format fixing if needed
- Terraform initialization and validation
- Enhanced progress tracking with phase-based EMR status:
  - "Provisioning EMR instances (Master + Core nodes) [Est: 3-5 min]"
  - "Installing EMR applications (Hadoop, Spark 3.5, Trino) [Est: 2-3 min]"
  - "Running bootstrap actions (Iceberg + Trino setup) [Est: 3-5 min]"
  - "Starting cluster services (YARN, HDFS, Trino) [Est: 2-3 min]"
- Automatic conflict resolution and resource imports
- Service verification (bastion nginx, EMR cluster, Trino)
- Reduced wait times (60 seconds removed from Trino verification)
- Detailed logging to `logs/deployment-YYYYMMDD-HHmmss.log`
- Timeline: 15-25 minutes

**3. Cleanup Script (`bin/cleanup.ps1`) - OPTIMIZED**
- Always runs comprehensive cleanup (no skipping)
- **80% faster security group cleanup**:
  - Parallel batch revoke of all rules
  - Parallel security group deletion
  - Reduced from minutes to seconds
- Enhanced VPC discovery with 3 fallback methods:
  1. Project tag search
  2. Name pattern matching (iceberg, data-migration, ambari)
  3. Environment tag search
- Always cleans VPCs regardless of Terraform state
- Default IAM cleanup (no prompts)
- Reduced wait times: 75 seconds saved per cleanup
- Force-delete for stuck resources
- Timeline: 5-10 minutes (was 10-15 minutes)

---

## Recent Improvements (Week of 2025-10-03)

### 1. Enhanced Deployment Progress Tracking
- **Phase-based EMR progress**: Shows specific phase of cluster creation with time estimates
- **Contextual descriptions**: Human-readable resource descriptions instead of Terraform resource names
- **Better visibility**: Clear indication of what's happening during long operations

### 2. Optimized Cleanup Performance
- **80% faster security group cleanup**: Parallel batch operations instead of sequential
- **75 seconds saved**: Reduced unnecessary wait times throughout cleanup
- **Always runs VPC cleanup**: No longer skips VPC cleanup after successful Terraform destroy
- **Multiple VPC discovery methods**: Finds VPCs even with incomplete/missing tags
- **Default IAM cleanup**: Removed user prompt, always performs complete cleanup

### 3. Improved PEM Key Management
- **Proper format**: Keys created in correct PEM format for SSH compatibility
- **Secure permissions**: FullControl for owner only with inheritance disabled
- **Persistent permissions**: Permissions no longer reset after operations
- **Backup copy security**: Same permissions applied to .ssh folder backup
- **Automatic validation**: ssh-keygen validation during creation

### 4. Better Error Handling
- **Automatic conflict resolution**: Imports existing resources instead of failing
- **Graceful recovery**: Handles partial deployments seamlessly
- **Clear error messages**: Actionable feedback for troubleshooting

---

## Resource Deployment Order

```
1. S3 Bucket (foundation for scripts/logs)
   ↓
2. VPC + Networking (subnets, NAT gateways, security groups)
   ↓
3. IAM Roles (service permissions)
   ↓
4. Credentials Module (populate S3 with bootstrap scripts)
   ↓
5. Bastion Host (nginx proxy for external access)
   ↓
6. Hive Metastore [OPTIONAL] (ECS + RDS + ALB)
   ↓
7. EMR Cluster (data processing engine)
   ↓
8. Service Verification (nginx, Trino, cluster health)
```

**Total Deployment Time**: 15-25 minutes (optimized from 20-35 minutes)

---

## Cost Optimization

### Features
1. **Auto-termination**: EMR clusters terminate after 1 hour of inactivity
2. **Auto-scaling**: Task nodes scale to zero during idle periods
3. **Single-AZ deployment option**: Reduces NAT Gateway costs for dev/test
4. **Right-sized instances**: Development optimized (m5.xlarge/m5.large)
5. **Spot instance support**: Available for task nodes
6. **Lifecycle policies**: S3 object version management reduces storage costs

### Estimated Monthly Cost

**Development Environment:**
- Active usage: ~$740/month
- With auto-termination: ~$150-300/month (60-80% reduction)

**Cost Breakdown:**
| Resource | Type | Est. Monthly Cost |
|----------|------|-------------------|
| EMR Master | m5.xlarge | ~$125 |
| EMR Core (2x) | m5.xlarge | ~$250 |
| EMR Task (avg 2x) | m5.large | ~$125 |
| Bastion Host | t3.small | ~$15 |
| ECS Fargate | 0.5 vCPU/1GB | ~$25 |
| RDS PostgreSQL | db.t3.micro | ~$25 |
| S3 Storage | 100 GB | ~$25 |
| NAT Gateway (2x) | Standard | ~$90 |
| Application Load Balancer | 1 ALB | ~$25 |
| Data Transfer | Moderate | ~$20 |

---

## Security Model

**Network Security:**
- All compute in private subnets
- Bastion host in public subnet with nginx proxy
- Security groups with principle of least privilege
- VPC endpoints avoid internet routing for AWS services

**Identity Security:**
- IAM roles with minimal required permissions
- Instance profiles for service authentication
- Secrets Manager for credential storage
- Secure SSH key management with proper permissions

**Data Security:**
- S3 encryption at rest (AES256)
- Public access blocked on all buckets
- TLS encryption for service communication (nginx with SSL)
- PEM keys with restrictive Windows ACLs

---

## Monitoring & Observability

**Metrics:**
- CloudWatch metrics for EMR cluster health
- ECS/Fargate container metrics
- Custom application metrics
- Deployment progress tracking with time estimates

**Logging:**
- Centralized S3 log storage
- CloudWatch Logs for real-time monitoring
- Detailed deployment logs: `logs/deployment-YYYYMMDD-HHmmss.log`
- Spark History Server (port 18080)
- Trino Web UI (port 8443)

**Log Locations:**
- EMR Bootstrap: `/var/log/spark-iceberg-setup.log`
- Trino: `/var/log/trino/server.log`
- Spark Driver: `/mnt/var/log/spark/spark-driver.log`
- Nginx: `/var/log/nginx/access.log`, `/var/log/nginx/error.log`
- S3 Logs: `s3://<bucket>/emr-logs/`
- Local Logs: `logs/deployment-*.log`

---

## Data Migration Examples

### Snowflake to Iceberg Migration

**Using Trino SQL:**
```sql
-- Create Iceberg table from Snowflake data
CREATE TABLE glue.default.customers AS
SELECT * FROM snowflake.public.customers;

-- Verify migration
SELECT 'Snowflake' as source, COUNT(*) as rows FROM snowflake.public.customers
UNION ALL
SELECT 'Iceberg' as source, COUNT(*) as rows FROM glue.default.customers;
```

**Using Python Toolkit:**
```bash
# Run migration with the toolkit
python iceberg-maintenance-toolkit.py migrate \
  --source "public.large_table" \
  --target "migrated_large_table" \
  --partitions "year,month" \
  --batch-size 500000
```

### Iceberg Table Maintenance

```bash
# Full maintenance on a table
python iceberg-maintenance-toolkit.py maintenance large_table

# Individual operations
python iceberg-maintenance-toolkit.py optimize large_table --target-size 256MB
python iceberg-maintenance-toolkit.py expire large_table --days 30
python iceberg-maintenance-toolkit.py orphans large_table --days 7
```

---

## Troubleshooting

### Common Issues

**PEM Key Permission Issues:**
```powershell
# Keys should be created with proper permissions automatically
# If issues persist, re-run setup:
.\bin\setup.ps1 -Environment dev

# Verify permissions
Get-Acl keys\ambari-emr-dev-key.pem | Format-List
```

**Deployment Failures:**
```bash
# Check detailed deployment logs
cat logs/deployment-*.log

# Validate Terraform state
cd terraform
terraform state list
```

**VPC/Security Group Cleanup Issues:**
```powershell
# Cleanup now uses multiple discovery methods and always runs
# If manual cleanup needed, check AWS Console for:
# - Security groups with dependencies
# - VPCs without proper tags
# - Network interfaces still attached

# Force cleanup
.\bin\cleanup.ps1 -Environment dev
```

**EMR Bootstrap Failures:**
```bash
# Check bootstrap logs in S3
aws s3 ls s3://<bucket>/emr-logs/<cluster-id>/node/<instance-id>/bootstrap-actions/

# Download and analyze
aws s3 cp s3://<bucket>/emr-logs/<cluster-id>/node/<instance-id>/bootstrap-actions/ ./logs/ --recursive
```

**Bastion/Nginx Issues:**
```bash
# SSH to bastion
ssh -i keys/ambari-emr-dev-key.pem ec2-user@<bastion-ip>

# Check nginx status
systemctl status nginx

# View nginx logs
sudo tail -f /var/log/nginx/error.log
```

---

## Cleanup Options

### Complete Cleanup (Recommended)
```powershell
# Removes ALL resources: EMR, VPC, Security Groups, IAM roles/policies
.\bin\cleanup.ps1 -Environment dev

# Features:
# - Always runs VPC cleanup
# - 80% faster security group cleanup
# - Multiple VPC discovery methods
# - No user prompts for IAM cleanup
```

### Setup Resources Only
```powershell
# Removes only IAM user, policy, key pair, and local files
# Keeps deployed infrastructure intact
.\bin\setup-cleanup.ps1 -Environment dev

# Useful for:
# - Rotating credentials
# - Recreating IAM resources
# - Keeping EMR cluster running
```

**⚠️ Warning**: Cleanup operations are irreversible. Always backup important data before cleanup.

---

## Documentation

Comprehensive documentation is available in the `docs/` directory:

- **[ARCHITECTURE.md](docs/ARCHITECTURE.md)**: Detailed architecture and component descriptions
- **[DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md)**: Step-by-step deployment instructions
- **[DATA_MIGRATION_GUIDE.md](docs/DATA_MIGRATION_GUIDE.md)**: Data migration workflows and best practices
- **[DEPLOYMENT_ANALYSIS.md](docs/DEPLOYMENT_ANALYSIS.md)**: Deep-dive into deployment process and resources

---

## Target Users

- **Data Engineers**: Migrating legacy Hadoop systems to cloud
- **Platform Engineers**: Building modern data lake infrastructure
- **DevOps Teams**: Managing production data processing clusters
- **Data Architects**: Designing multi-catalog data strategies

---

## Key Design Decisions

### Environment-Based Configuration System

The new wrapper script system (`bin/` folder) provides:
1. **Separation of Concerns**: Wrapper scripts handle user input, core scripts handle logic
2. **Environment Isolation**: Dev and prod configurations completely separate
3. **Reusability**: Core scripts called by multiple wrappers
4. **Safety**: Extra confirmation for production operations

### Optimized Deployment Progress

Enhanced progress tracking shows:
1. **What's happening**: Clear phase descriptions (not just resource names)
2. **How long it takes**: Time estimates for each phase
3. **Overall progress**: Elapsed time and resource count
4. **Current phase**: Real-time updates as EMR cluster provisions

### Fast and Reliable Cleanup

Cleanup optimizations deliver:
1. **Speed**: Parallel batch operations for independent resources
2. **Reliability**: Multiple discovery methods ensure nothing is missed
3. **Completeness**: Always runs VPC cleanup regardless of Terraform state
4. **Simplicity**: No user prompts, sensible defaults

### Secure Key Management

PEM key security ensures:
1. **Correct format**: ssh-keygen validated PEM format
2. **Persistent permissions**: Inheritance disabled, FullControl for owner only
3. **No resets**: Permissions managed only in setup.ps1, not touched elsewhere
4. **Backup security**: Same permissions for .ssh folder copies

---

## Support and Contribution

For issues, questions, or contributions:
1. Check the comprehensive documentation in `docs/`
2. Review deployment logs in `logs/` folder
3. Use diagnostic scripts for troubleshooting
4. Contact the infrastructure team

---

## License

This project is proprietary infrastructure code for KSN Iceberg Maintenance project.

---

**Last Updated**: 2025-10-03
**Project Version**: 2.0 (Major Update)
**Terraform Version**: >= 1.0
**AWS Provider Version**: ~> 5.0
**PowerShell Version**: >= 7.0

---

## Changelog

### Version 2.0 (2025-10-03) - Major Performance & Reliability Update

**Deployment Improvements:**
- Added phase-based EMR deployment progress with time estimates
- Enhanced resource descriptions for better visibility
- Removed 60-second Trino wait (faster deployments)
- Improved automatic conflict resolution

**Cleanup Improvements:**
- 80% faster security group cleanup with parallel batch operations
- 75 seconds total time saved by reducing unnecessary waits
- VPC cleanup always runs (multiple discovery methods)
- IAM cleanup now default (no prompts)
- Reduced cleanup time from 10-15 min to 5-10 min

**Security Improvements:**
- Proper PEM key format and Windows permissions
- Inheritance disabled to prevent permission resets
- Folder-level security for keys directory
- Persistent permissions across operations

**Architecture Improvements:**
- New environment-based wrapper script system
- Separated core logic from user interface
- Enhanced error handling and recovery
- Better progress tracking and logging
