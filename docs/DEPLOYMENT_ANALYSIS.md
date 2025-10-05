# Comprehensive Analysis: `ambari-emr-deploy.ps1` Deployment Script

## Executive Summary

The `ambari-emr-deploy.ps1` script orchestrates the deployment of a comprehensive **data migration and Iceberg maintenance infrastructure** on AWS. This infrastructure is designed to facilitate the migration of data from legacy systems (particularly Ambari/Hadoop environments) to modern Apache Iceberg-based data lakes with multi-catalog support.

---

## Step-by-Step Deployment Analysis

### **STEP 1: Pre-deployment Checks and State Management**

**What it does:**
- Detects existing deployments through state files (`deployed-resources.txt`, `terraform.tfstate`)
- Provides options to continue, clean, or cancel deployment
- Validates required EC2 key pair exists (`ambari-emr-dev-key`)

**Why it's important:**
- Prevents accidental resource duplication
- Enables safe infrastructure updates
- Ensures proper access credentials are available

---

### **STEP 2: Terraform Initialization**

**What it does:**
- Runs `terraform init` to download required providers (AWS ~5.0, Random ~3.1)

**AWS Resources Prepared:**
- No resources created yet, but establishes connection to AWS provider

---

### **STEP 3: Configuration Management**

**What it does:**
- Copies base configuration from `environments/dev/terraform.tfvars`
- Enables Hive catalog feature (`hive_catalog = true`)
- Generates unique S3 bucket name with timestamp to avoid conflicts

**Configuration Values Applied:**
- **Project**: `iceberg-data-migration`
- **Environment**: `dev`
- **Region**: `ap-southeast-1`
- **Network**: Multi-AZ setup with 2 availability zones
- **S3 Bucket**: `ambari-im-emr-dev-ap-southeast-1-YYYYMMDD-HHMM-XXXX`

---

### **STEP 4: Terraform Validation**

**What it does:**
- Validates Terraform configuration syntax and logic
- Ensures all dependencies can be resolved

---

### **STEP 5: Deployment Planning with Conflict Resolution**

**What it does:**
- Creates detailed deployment plan
- Automatically handles S3 bucket conflicts by importing existing buckets
- Shows resource change summary (add/modify/delete counts)

**Smart Conflict Handling:**
- If S3 bucket already exists, imports it into Terraform state
- Regenerates plan after successful import

---

### **STEP 6: Infrastructure Deployment**

**What it does:**
- Executes `terraform apply` with generated plan
- Creates comprehensive tracking in `deployed-resources.txt`
- Captures deployment outputs and resource information

---

## AWS Resources Created and Their Purposes

### **1. Network Infrastructure (VPC Module)**

| Resource | Purpose | Configuration |
|----------|---------|---------------|
| **VPC** | Isolated network environment | CIDR: 10.1.0.0/16 |
| **Public Subnets (2)** | Internet-facing resources | 10.1.101.0/24, 10.1.102.0/24 |
| **Private Subnets (2)** | Secure internal resources | 10.1.1.0/24, 10.1.2.0/24 |
| **Internet Gateway** | Internet access for public subnet | Attached to VPC |
| **NAT Gateways (2)** | Outbound internet for private subnet | One per AZ for HA |
| **Elastic IPs (2)** | Static IPs for NAT gateways | Associated with NAT gateways |
| **Route Tables** | Network traffic routing | Separate for public/private |
| **VPC Endpoints** | Direct AWS service access | S3 and DynamoDB endpoints |

**Why Multi-AZ:** Required for RDS database high availability and load balancer distribution.

---

### **2. Security Infrastructure (Security Module)**

| Resource | Purpose | Configuration |
|----------|---------|---------------|
| **EMR Master Security Group** | EMR master node access | SSH (22), Trino (8443), Spark History (18080), JupyterHub (9443), YARN (8088), HDFS (9870) |
| **EMR Slave Security Group** | EMR worker node communication | SSH (22), internal cluster communication |
| **EMR Service Access Security Group** | EMR managed service communication | HTTPS (9443, 8443) for AWS EMR service |
| **Security Group Rules** | Inter-service communication | Master↔Slave, Service Access↔Cluster |

**Why These Ports:**
- **8443**: Trino HTTPS UI and API
- **9443**: JupyterHub and EMR managed communication
- **18080**: Spark History Server
- **8088**: YARN ResourceManager UI
- **9870**: HDFS NameNode UI

---

### **3. Identity and Access Management (IAM Module)**

| Role | Purpose | Permissions |
|------|---------|-------------|
| **EMR Service Role** | EMR cluster management | `AmazonElasticMapReduceRole` |
| **EMR Instance Profile Role** | EC2 instance permissions | S3 access, Glue catalog, Secrets Manager, CloudWatch |
| **EMR Autoscaling Role** | Cluster auto-scaling | `AmazonElasticMapReduceforAutoScalingRole` |

**Custom Policies Created:**
- **S3 Access**: Full access to project bucket + AWS logs buckets
- **Glue Catalog Access**: Complete Glue Data Catalog operations
- **Secrets Manager Access**: Retrieve Snowflake/LDAP/Polaris credentials
- **CloudWatch Access**: Metrics and logging

---

### **4. Storage Infrastructure (S3 Module)**

| Resource | Purpose | Configuration |
|----------|---------|---------------|
| **S3 Bucket** | Central storage for data/logs/scripts | Unique timestamped name |
| **Bucket Versioning** | Object version control | Enabled |
| **Encryption** | Data security | AES256 server-side encryption |
| **Public Access Block** | Security hardening | All public access blocked |

**Bucket Usage:**
- `/bootstrap/` - Initialization scripts
- `/logs/` - EMR and application logs
- `/scripts/` - Maintenance and utility scripts
- `/warehouse/` - Iceberg table storage
- `/spark-logs/` - Spark History Server logs

---

### **5. Credentials Management (Credentials Module)**

| Resource | Purpose | Sensitive Data |
|----------|---------|----------------|
| **Snowflake Secrets** | Data migration credentials | Username, password, account details |
| **LDAP Secrets** | Authentication credentials | Bind DN, password, server config |
| **Polaris Secrets** | Catalog credentials | OAuth2 client credentials |
| **Hive Secrets** | Metastore credentials | Database connection info |

**S3 Bootstrap Scripts:**
- `setup-credentials.sh` - Retrieves and configures all credentials
- Secure credential validation and testing utilities

---

### **6. External Hive Metastore (ECS-Hive Module) - Conditional**

**Only deployed when `hive_catalog = true`**

| Resource | Purpose | Specifications |
|----------|---------|----------------|
| **ECS Cluster** | Container orchestration | Fargate with Container Insights |
| **Application Load Balancer** | High availability & service discovery | Internal ALB, port 9083, health checks |
| **ALB Target Group** | Load balancer routing | IP targets, health monitoring |
| **ALB Listener** | Traffic forwarding | HTTP listener on port 9083 |
| **ECS Service** | Hive Metastore container | Apache Hive 3.1.3 on Fargate |
| **RDS Database** | Metadata storage | PostgreSQL 15.7, encrypted |
| **CloudWatch Logs** | Service monitoring | Container and application logs |

**Why the Load Balancer is Critical:**

The Application Load Balancer is essential for the Hive Metastore service because:

1. **High Availability**: ECS Fargate tasks can be replaced, moved, or restarted at any time. The ALB provides a stable endpoint with consistent DNS name that EMR clusters can rely on.

2. **Health Monitoring**: The ALB continuously checks the `/health` endpoint every 30 seconds and automatically routes traffic away from unhealthy instances.

3. **Service Discovery**: Instead of EMR clusters having to track dynamic ECS task IP addresses, they connect to the ALB's stable DNS name on port 9083.

4. **Zero-Downtime Updates**: When Hive Metastore containers need to be updated or restarted, the ALB ensures traffic only goes to healthy instances.

5. **Future Scaling**: Although typically single instance, the ALB enables running multiple Hive Metastore instances for higher throughput if needed.

**Network Architecture:**
- Internal ALB distributes traffic to ECS tasks
- RDS in private subnets with database subnet group
- Security groups control access between EMR ↔ ALB ↔ ECS ↔ RDS

---

### **7. EMR Data Migration Cluster (Primary Workload)**

| Resource | Purpose | Configuration |
|----------|---------|---------------|
| **EMR Cluster** | Data processing engine | EMR 7.0.0 (Spark 3.5, Trino, Hadoop) |
| **Master Node** | Cluster coordination | m5.xlarge instance |
| **Core Nodes (2)** | Data storage & processing | m5.xlarge instances with EBS |
| **Task Nodes** | Auto-scaling processing | m5.large (0-8 instances) |

**Applications Installed:**
- **Apache Spark 3.5** - Data processing engine
- **Trino** - Distributed SQL query engine
- **Hadoop** - Distributed file system and resource management

**Auto-scaling Configuration:**
- Scale out when YARN memory < 15%
- Scale in when YARN memory > 75%
- 5-minute cooldown periods

**Bootstrap Actions:**
1. **Credentials Setup** - Configure external system access
2. **Spark-Iceberg Configuration** - Enable Iceberg support
3. **Trino Catalog Configuration** - Setup multi-catalog access

---

### **8. Feature Flags and Progressive Deployment**

**Base Features (Always Enabled):**
- AWS Glue Catalog integration
- Apache Iceberg support
- Snowflake data migration capabilities

**Progressive Features (Configurable):**
- External Hive Metastore (`hive_catalog = true` in deployment)
- Polaris Catalog support
- LDAP authentication
- Apache Ranger authorization

---

## Resource Dependencies and Deployment Order

```
Deployment Dependency Chain:

1. S3 Bucket (Foundation)
   ↓
2. VPC Infrastructure (Networking)
   ↓
3. Security Groups (Access Control)
   ↓
4. IAM Roles (Permissions)
   ↓
5. Credentials Module (Bootstrap Scripts)
   ↓
6. Hive Metastore (If enabled) (External Catalog)
   │   ├── RDS Database
   │   ├── ECS Cluster & Service
   │   └── Application Load Balancer
   ↓
7. EMR Cluster (Primary Workload)
```

**Dependency Chain:**
1. **S3 Bucket** - Created first for bootstrap script storage
2. **VPC/Networking** - Foundation for all services
3. **Security Groups** - Network access control
4. **IAM Roles** - Service permissions
5. **Credentials Module** - Populates S3 with bootstrap scripts
6. **Hive Metastore** - (If enabled) External catalog service with ALB for HA
7. **EMR Cluster** - Primary workload with all dependencies ready

---

## Security Model

**Network Security:**
- Private subnets for all compute resources
- Security groups with principle of least privilege
- VPC endpoints for direct AWS service access

**Identity Security:**
- IAM roles with minimal required permissions
- Instance profiles for service-to-service authentication
- Secrets Manager for credential management

**Data Security:**
- S3 encryption at rest (AES256)
- All public bucket access blocked
- Encrypted RDS storage
- TLS encryption for service communication

---

## Cost Optimization Features

**Auto-termination:**
- EMR cluster auto-terminates after 1 hour of inactivity
- Task instances scale to zero during idle periods

**Resource Sizing:**
- Development-optimized instance types
- Minimal core instance count (2)
- Single-region deployment

**Storage Efficiency:**
- S3 lifecycle policies can be added
- Iceberg format provides compression and columnar storage

---

## Monitoring and Observability

**CloudWatch Integration:**
- EMR cluster metrics and alarms
- ECS service and container metrics
- Custom application metrics

**Logging:**
- Centralized S3 log storage
- CloudWatch log groups for real-time monitoring
- Spark History Server for job analysis

---

## Data Migration Capabilities

**Source Systems Supported:**
- Snowflake (primary migration target)
- Existing Hive/Hadoop systems
- S3 data lakes
- Any JDBC-compatible database

**Target Formats:**
- Apache Iceberg tables (primary)
- Delta Lake compatibility
- Traditional Parquet/ORC formats

**Catalog Integration:**
- AWS Glue Data Catalog (primary)
- External Hive Metastore (progressive)
- Polaris Catalog (future-ready)

---

## Total Infrastructure Cost Estimate (Development Environment)

### Compute Resources
| Resource | Instance Type | Quantity | Est. Monthly Cost |
|----------|---------------|----------|-------------------|
| EMR Master | m5.xlarge | 1 | ~$125 |
| EMR Core | m5.xlarge | 2 | ~$250 |
| EMR Task (avg) | m5.large | 2 | ~$125 |
| ECS Fargate | 0.5 vCPU/1GB | 1 task | ~$25 |

### Storage & Database
| Resource | Type | Size | Est. Monthly Cost |
|----------|------|------|-------------------|
| RDS PostgreSQL | db.t3.micro | 20 GB | ~$25 |
| S3 Storage | Standard | 100 GB | ~$25 |
| EBS Volumes | gp3 | 320 GB total | ~$32 |

### Network & Load Balancing
| Resource | Type | Est. Monthly Cost |
|----------|------|-------------------|
| NAT Gateway | 2 instances | ~$90 |
| **Application Load Balancer** | **1 ALB** | **~$25** |
| Data Transfer | Moderate usage | ~$20 |

**Estimated Total: ~$740/month** (with auto-termination reducing actual costs by 60-80%)

**Note**: The ALB contributes ~$25/month but is essential for Hive Metastore high availability.

---

## Deployment Timeline

| Phase | Duration | Activities |
|-------|----------|------------|
| **Planning** | 2-5 minutes | State detection, configuration preparation |
| **Validation** | 1-2 minutes | Terraform syntax and dependency validation |
| **Network Setup** | 3-5 minutes | VPC, subnets, security groups, NAT gateways |
| **Database** | 5-8 minutes | RDS PostgreSQL instance creation |
| **Load Balancer & Container Services** | 3-5 minutes | ALB, ECS cluster, Fargate tasks |
| **EMR Cluster** | 8-12 minutes | EMR provisioning and bootstrap execution |
| **Total** | **20-35 minutes** | Complete infrastructure deployment |

---

## Post-Deployment Access Points

### Management Interfaces
- **Trino UI**: `https://<emr-master-dns>:8443`
- **Spark History Server**: `http://<emr-master-dns>:18080`
- **YARN ResourceManager**: `http://<emr-master-dns>:8088`
- **HDFS NameNode**: `http://<emr-master-dns>:9870`

### SSH Access
```bash
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>
```

### Service Endpoints
- **Hive Metastore**: `<alb-dns>:9083` (internal, accessed via ALB)
- **S3 Bucket**: `s3://ambari-im-emr-dev-ap-southeast-1-<timestamp>`

---

## Key Insight: Why the Load Balancer is Essential

The Application Load Balancer is not optional - it's a critical infrastructure component that ensures:

1. **Reliable Metastore Access**: EMR clusters need consistent access to metadata
2. **High Availability**: Automatic failover when Hive Metastore containers restart
3. **Health Monitoring**: Continuous health checks ensure only healthy instances serve traffic
4. **Service Discovery**: Stable DNS endpoint eliminates need to track dynamic container IPs

Without the ALB, EMR clusters would lose metastore connectivity every time ECS restarts the Hive container, causing job failures and data inconsistencies.

---

This infrastructure provides a comprehensive, production-ready environment for migrating from legacy Hadoop/Ambari systems to modern cloud-native data processing with Apache Iceberg, while maintaining backward compatibility through progressive migration features.