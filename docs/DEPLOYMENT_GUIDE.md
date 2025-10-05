# EMR Infrastructure Deployment Guide

This guide walks you through deploying the production-grade EMR infrastructure with Trino and Spark.

## Prerequisites

### Required Tools
- [Terraform](https://www.terraform.io/) >= 1.0
- [AWS CLI](https://aws.amazon.com/cli/) >= 2.0
- [jq](https://stedolan.github.io/jq/) for JSON processing
- SSH client for cluster access

### AWS Configuration
1. Configure AWS credentials:
   ```bash
   aws configure
   ```

2. Ensure your AWS user/role has the following permissions:
   - EMR Full Access
   - EC2 Full Access
   - VPC Full Access
   - S3 Full Access
   - IAM permissions for role creation
   - CloudWatch permissions

## Pre-Deployment Setup

### 1. Create S3 Bucket
Create an S3 bucket for EMR logs and configurations:
```bash
aws s3 mb s3://your-emr-bucket-unique-name
```

### 2. Create EC2 Key Pair
Create an EC2 key pair for SSH access:
```bash
aws ec2 create-key-pair --key-name your-emr-keypair --query 'KeyMaterial' --output text > ~/.ssh/emr-keypair.pem
chmod 600 ~/.ssh/emr-keypair.pem
```

### 3. Generate SSL Certificates
Generate SSL certificates for Trino:
```bash
./scripts/deployment/generate-certificates.sh your-emr-bucket-unique-name
```

### 4. Configure Environment Variables
Update the terraform.tfvars file for your environment:

#### For Development (`terraform/environments/dev/terraform.tfvars`):
```hcl
# Update these values
key_name = "your-emr-keypair"
s3_bucket_name = "your-emr-bucket-unique-name"
allowed_cidr_blocks = ["YOUR_IP/32"]

# Update Snowflake configuration
snowflake_config = {
  account   = "your-snowflake-account"
  database  = "DEV_DB"
  warehouse = "DEV_WH"
  schema    = "PUBLIC"
}

# Update LDAP configuration
ldap_config = {
  url                  = "ldaps://your-ldap-server:636"
  bind_dn             = "CN=TrinoService,OU=ServiceAccounts,DC=yourcompany,DC=com"
  user_base_dn        = "OU=Users,DC=yourcompany,DC=com"
  group_base_dn       = "OU=Groups,DC=yourcompany,DC=com"
  user_search_filter  = "(&(objectClass=person)(sAMAccountName=${USER}))"
  group_search_filter = "(&(objectClass=group)(member=${USER_DN}))"
}
```

#### For Production (`terraform/environments/prod/terraform.tfvars`):
```hcl
# Update with production values
key_name = "your-prod-keypair"
s3_bucket_name = "your-prod-emr-bucket-unique-name"
allowed_cidr_blocks = [
  "10.0.0.0/8",    # Internal network
  "172.16.0.0/12", # VPN network
]

# Configure for production workloads
master_instance_type = "m5.2xlarge"
core_instance_count = 5
task_instance_count_max = 50

# Enable security features
encryption_at_rest = true
encryption_in_transit = true
enable_termination_protection = true
```

## Deployment Steps

### 1. Validate Configuration
Before deploying, validate your configuration:
```bash
./scripts/deployment/deploy.sh -e dev -v
```

### 2. Plan Deployment
Review the deployment plan:
```bash
./scripts/deployment/deploy.sh -e dev -p
```

### 3. Deploy to Development
Deploy to development environment:
```bash
./scripts/deployment/deploy.sh -e dev
```

### 4. Verify Deployment
Check cluster status:
```bash
./scripts/maintenance/cluster-status.sh -e dev -d
```

### 5. Deploy to Production
After testing in development:
```bash
./scripts/deployment/deploy.sh -e prod -p  # Plan first
./scripts/deployment/deploy.sh -e prod     # Deploy with confirmation
```

## Post-Deployment Configuration

### 1. Access the Cluster
SSH to the master node:
```bash
ssh -i ~/.ssh/emr-keypair.pem hadoop@<MASTER_PUBLIC_DNS>
```

### 2. Verify Services
Check that all services are running:
- Trino: `https://<MASTER_DNS>:8443`
- Spark History Server: `https://<MASTER_DNS>:18080`
- Jupyter: `https://<MASTER_DNS>:9443`
- YARN: `http://<MASTER_DNS>:8088`

### 3. Test Catalogs
Connect to Trino and test catalogs:
```sql
-- Test Hive catalog
SHOW CATALOGS;
SHOW SCHEMAS IN hive;

-- Test Glue catalog
SHOW SCHEMAS IN glue_catalog;

-- Test Polaris catalog (if configured)
SHOW SCHEMAS IN polaris;

-- Test Snowflake catalog (if configured)
SHOW SCHEMAS IN snowflake;
```

### 4. Create Test Tables
Create test Iceberg tables:
```sql
-- Create a test database
CREATE SCHEMA glue_catalog.test_db;

-- Create an Iceberg table
CREATE TABLE glue_catalog.test_db.sample_table (
    id bigint,
    name varchar,
    created_at timestamp
) WITH (
    format = 'PARQUET',
    partitioning = ARRAY['bucket(id, 10)']
);

-- Insert test data
INSERT INTO glue_catalog.test_db.sample_table VALUES
(1, 'Test Record', current_timestamp);

-- Query the table
SELECT * FROM glue_catalog.test_db.sample_table;
```

## Monitoring and Maintenance

### 1. Monitor Cluster Health
Use the status script to monitor the cluster:
```bash
./scripts/maintenance/cluster-status.sh -e prod -d
```

### 2. Create Backups
Regular backup of cluster configuration:
```bash
./scripts/maintenance/backup-cluster.sh -e prod -b your-backup-bucket
```

### 3. View Logs
Access logs through CloudWatch or S3:
- CloudWatch Log Groups: `/aws/emr/trino/*`, `/aws/emr/spark/*`
- S3 Logs: `s3://your-bucket/logs/`

### 4. Scale the Cluster
Modify task instance counts in terraform.tfvars and redeploy:
```bash
# Update task_instance_count_max in terraform.tfvars
./scripts/deployment/deploy.sh -e prod
```

## Troubleshooting

### Common Issues

#### 1. Bootstrap Script Failures
Check bootstrap logs:
```bash
aws s3 ls s3://your-bucket/logs/<cluster-id>/node/<instance-id>/bootstrap-actions/
```

#### 2. Trino Not Starting
SSH to master node and check:
```bash
sudo systemctl status trino
sudo journalctl -u trino -f
```

#### 3. Authentication Issues
Verify LDAP connectivity:
```bash
# On master node
ldapsearch -H "ldaps://your-ldap-server:636" -D "bind_dn" -W -b "user_base_dn" "(sAMAccountName=test_user)"
```

#### 4. Catalog Connection Issues
Check catalog configurations:
```bash
# On master node
ls -la /etc/trino/catalog/
cat /etc/trino/catalog/hive.properties
```

### Getting Help
1. Check the logs in CloudWatch
2. Review the cluster status with detailed output
3. SSH to the cluster and check service status
4. Review the Terraform plan output for configuration issues

## Cleanup

### Destroy Development Environment
```bash
./scripts/deployment/deploy.sh -e dev -d
```

### Destroy Production Environment
```bash
./scripts/deployment/deploy.sh -e prod -d -a  # Auto-approve for automation
```

**Note**: Be very careful with the destroy command, especially in production. Always backup important data before destroying the infrastructure.

## Security Considerations

1. **Network Security**: Use restrictive CIDR blocks in `allowed_cidr_blocks`
2. **Encryption**: Enable encryption at rest and in transit for production
3. **Authentication**: Configure LDAP properly with appropriate group mappings
4. **Access Control**: Review and customize the RBAC rules in `configs/auth/rules.json`
5. **Secrets Management**: Store sensitive information in AWS Secrets Manager
6. **Regular Updates**: Keep the EMR release label and applications updated

## Performance Tuning

1. **Instance Types**: Choose appropriate instance types based on workload
2. **Auto Scaling**: Configure task instance auto-scaling for variable workloads
3. **Memory Settings**: Tune JVM heap sizes in Trino and Spark configurations
4. **Parallelism**: Adjust Trino and Spark parallelism settings
5. **Storage**: Use appropriate EBS volume types and sizes

This completes the deployment guide. For specific use cases and advanced configurations, refer to the individual service documentation and the configuration files in the `configs/` directory.