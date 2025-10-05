# Credentials Setup Guide for EMR Data Migration

This guide explains how to securely configure credentials for Snowflake, Polaris, LDAP, and other external systems used by your EMR data migration cluster.

## Overview

The architecture uses **AWS Secrets Manager** to securely store and manage all external credentials. This approach provides:

- ✅ **Security**: Credentials encrypted at rest and in transit
- ✅ **Rotation**: Built-in credential rotation capabilities
- ✅ **Auditing**: CloudTrail logging of credential access
- ✅ **Integration**: Seamless integration with EMR and applications
- ✅ **Separation**: Different credentials per environment

## 1. Setting Up Credentials

### Method 1: Using Terraform Variables (Recommended)

Create environment-specific credential files:

#### For Development Environment
```bash
# Create dev/secrets.tfvars (never commit this file!)
cat > terraform/environments/dev/secrets.tfvars << 'EOF'
# Snowflake Credentials
snowflake_username = "your-snowflake-username"
snowflake_password = "your-snowflake-password"

# Polaris Credentials (if using Polaris catalog)
polaris_client_id = "your-polaris-client-id"
polaris_client_secret = "your-polaris-client-secret"

# LDAP Credentials (if using LDAP auth)
ldap_bind_password = "your-ldap-service-password"

# Hive Credentials (if using external Hive)
hive_db_password = "your-hive-db-password"
EOF

# Add to .gitignore to prevent accidental commits
echo "*/secrets.tfvars" >> .gitignore
```

#### Deploy with Credentials
```bash
./scripts/deploy-incremental.sh dev \
  -var-file="environments/dev/secrets.tfvars"
```

### Method 2: Using Environment Variables

```bash
# Export credential variables
export TF_VAR_snowflake_username="your-username"
export TF_VAR_snowflake_password="your-password"
export TF_VAR_polaris_client_id="your-client-id"
export TF_VAR_polaris_client_secret="your-client-secret"

# Deploy normally
./scripts/deploy-incremental.sh dev
```

### Method 3: Manual AWS Secrets Manager Setup

If you prefer to create secrets manually:

```bash
# Create Snowflake credentials
aws secretsmanager create-secret \
  --name "iceberg-data-migration-dev-snowflake-credentials" \
  --description "Snowflake credentials for data migration" \
  --secret-string '{
    "username": "your-username",
    "password": "your-password",
    "account": "your-account",
    "warehouse": "COMPUTE_WH",
    "database": "YOUR_DB",
    "schema": "PUBLIC",
    "role": "YOUR_ROLE"
  }'

# Create Polaris credentials
aws secretsmanager create-secret \
  --name "iceberg-data-migration-dev-polaris-credentials" \
  --description "Polaris catalog credentials" \
  --secret-string '{
    "uri": "https://your-polaris.example.com",
    "token_endpoint": "https://your-polaris.example.com/oauth/token",
    "client_id": "your-client-id",
    "client_secret": "your-client-secret",
    "scope": "PRINCIPAL_ROLE:ALL"
  }'
```

## 2. Credential Configuration Per Service

### Snowflake Configuration

**Required Information:**
- Username and Password (or Key Pair authentication)
- Account identifier (e.g., `xy12345.us-east-1`)
- Warehouse name
- Database and Schema names
- Role name

**Terraform Configuration:**
```hcl
# In terraform.tfvars or secrets.tfvars
snowflake_username = "data_migration_user"
snowflake_password = "SecurePassword123!"

# Snowflake connection details
snowflake_config = {
  account   = "xy12345.us-east-1"
  database  = "ANALYTICS"
  warehouse = "COMPUTE_WH"
  schema    = "PUBLIC"
}
```

**Verification:**
```sql
-- Test connection in Snowflake
SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE();
```

### Polaris Configuration

**Required Information:**
- Polaris URI
- OAuth2 token endpoint
- Client ID and Secret
- Scope (permissions)

**Terraform Configuration:**
```hcl
polaris_uri = "https://your-polaris.example.com"
polaris_token_endpoint = "https://your-polaris.example.com/oauth/token"
polaris_client_id = "emr-data-migration"
polaris_client_secret = "your-client-secret"
```

### LDAP Configuration

**Required Information:**
- LDAP server URL
- Service account DN and password
- User and group base DNs
- Search filters

**Terraform Configuration:**
```hcl
ldap_bind_password = "service-account-password"

ldap_config = {
  url = "ldaps://ldap.yourcompany.com:636"
  bind_dn = "CN=TrinoService,OU=ServiceAccounts,DC=yourcompany,DC=com"
  user_base_dn = "OU=Users,DC=yourcompany,DC=com"
  group_base_dn = "OU=Groups,DC=yourcompany,DC=com"
  user_search_filter = "(&(objectClass=person)(sAMAccountName=${USER}))"
  group_search_filter = "(&(objectClass=group)(member=${USER_DN}))"
}
```

### AWS Glue (No Additional Credentials Required)

Glue uses IAM roles attached to EMR - no additional credentials needed.

## 3. Using Credentials in Applications

### On EMR Cluster

After deployment, credentials are automatically available:

#### Environment Variables
```bash
# Snowflake
echo $SNOWFLAKE_USER
echo $SNOWFLAKE_ACCOUNT
# (password not exposed in environment)

# Load all credentials
source /usr/local/bin/load-credentials
```

#### Configuration Files
```bash
# View available credential files
ls /etc/emr/credentials/

# Source specific credentials
source /etc/emr/credentials/snowflake.properties
```

#### Using the Credential Helper
```bash
# Download and use the credential helper
aws s3 cp s3://your-bucket/scripts/credential-helper.py .

# Get Snowflake credentials as JSON
python credential-helper.py get snowflake arn:aws:secretsmanager:us-east-1:123456789:secret:snowflake-creds

# Get credentials as environment variables
python credential-helper.py get snowflake arn:aws:secretsmanager:us-east-1:123456789:secret:snowflake-creds --format env

# Test connection
python credential-helper.py test snowflake arn:aws:secretsmanager:us-east-1:123456789:secret:snowflake-creds
```

### In Spark Applications

#### Using Environment Variables
```python
from pyspark.sql import SparkSession
import os

spark = SparkSession.builder \
    .appName("SnowflakeMigration") \
    .config("spark.sql.catalog.snowflake", "net.snowflake.spark.snowflake.SnowflakeSparkCatalog") \
    .config("spark.sql.catalog.snowflake.sfURL", os.getenv("SNOWFLAKE_URL")) \
    .config("spark.sql.catalog.snowflake.sfUser", os.getenv("SNOWFLAKE_USER")) \
    .config("spark.sql.catalog.snowflake.sfPassword", os.getenv("SNOWFLAKE_PASSWORD")) \
    .config("spark.sql.catalog.snowflake.sfDatabase", os.getenv("SNOWFLAKE_DATABASE")) \
    .config("spark.sql.catalog.snowflake.sfSchema", os.getenv("SNOWFLAKE_SCHEMA")) \
    .config("spark.sql.catalog.snowflake.sfWarehouse", os.getenv("SNOWFLAKE_WAREHOUSE")) \
    .getOrCreate()

# Read from Snowflake
df = spark.table("snowflake.public.source_table")

# Write to Iceberg
df.writeTo("glue.default.target_table").create()
```

#### Using Credential Helper
```python
import subprocess
import json

# Get credentials programmatically
result = subprocess.run([
    "python", "credential-helper.py", "get", "snowflake",
    "arn:aws:secretsmanager:us-east-1:123456789:secret:snowflake-creds"
], capture_output=True, text=True)

creds = json.loads(result.stdout)

spark = SparkSession.builder \
    .config("spark.sql.catalog.snowflake.sfUser", creds["username"]) \
    .config("spark.sql.catalog.snowflake.sfPassword", creds["password"]) \
    .getOrCreate()
```

### In Trino Queries

Credentials are automatically configured in Trino catalog properties. Just use the catalogs:

```sql
-- Query Snowflake (credentials auto-configured)
SELECT * FROM snowflake.public.customers LIMIT 10;

-- Query Polaris (credentials auto-configured)
SELECT * FROM polaris.warehouse.products LIMIT 10;

-- Cross-catalog join
SELECT c.customer_id, c.name, p.product_name
FROM snowflake.public.customers c
JOIN polaris.warehouse.products p ON c.product_id = p.id;
```

## 4. Security Best Practices

### Credential Rotation

#### Automated Rotation (Recommended)
```bash
# Enable automatic rotation in Secrets Manager
aws secretsmanager update-secret \
  --secret-id "snowflake-credentials" \
  --secret-string '{"username":"new-user","password":"new-password"}' \
  --description "Rotated $(date)"
```

#### Manual Rotation Process
1. Update credentials in external system (Snowflake, Polaris, etc.)
2. Update secret in AWS Secrets Manager
3. Restart EMR applications or cluster
4. Validate connectivity

### Access Control

#### IAM Policy for Secrets Access
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue"
      ],
      "Resource": [
        "arn:aws:secretsmanager:us-east-1:123456789:secret:*-snowflake-credentials*",
        "arn:aws:secretsmanager:us-east-1:123456789:secret:*-polaris-credentials*"
      ],
      "Condition": {
        "StringEquals": {
          "aws:RequestedRegion": "us-east-1"
        }
      }
    }
  ]
}
```

#### Environment Separation
```bash
# Different secrets per environment
dev-snowflake-credentials
staging-snowflake-credentials
prod-snowflake-credentials
```

### Monitoring and Auditing

#### Enable CloudTrail Logging
```bash
# Monitor secrets access
aws logs filter-log-events \
  --log-group-name CloudTrail/SecretsManager \
  --filter-pattern "{ $.eventName = GetSecretValue }"
```

#### Set up Alarms
```bash
# Alert on unusual secrets access
aws cloudwatch put-metric-alarm \
  --alarm-name "SecretsManagerUnusualAccess" \
  --metric-name GetSecretValue \
  --namespace AWS/SecretsManager \
  --statistic Sum \
  --period 300 \
  --evaluation-periods 2 \
  --threshold 10
```

## 5. Troubleshooting

### Common Issues

#### 1. Credentials Not Found
```bash
# Check if secrets exist
aws secretsmanager list-secrets --query 'SecretList[?contains(Name, `snowflake`)].Name'

# Verify EMR can access secrets
aws secretsmanager get-secret-value --secret-id "your-secret-name"
```

#### 2. Authentication Failures
```bash
# Validate credentials on EMR
validate-credentials

# Test specific service
python credential-helper.py test snowflake arn:aws:secretsmanager:us-east-1:123:secret:snowflake-creds
```

#### 3. Permission Errors
```bash
# Check IAM role permissions
aws iam get-role-policy --role-name EMR_EC2_DefaultRole --policy-name SecretsManagerPolicy

# Check EMR cluster role
aws emr describe-cluster --cluster-id j-XXXXXXXXXX --query 'Cluster.Ec2InstanceAttributes.IamInstanceProfile'
```

### Debug Commands

```bash
# On EMR cluster
sudo tail -f /var/log/credentials-setup.log    # Bootstrap log
sudo cat /etc/emr/credentials/snowflake.properties  # Credential file
env | grep SNOWFLAKE                           # Environment variables

# Test individual connections
trino --server localhost:8443 --catalog snowflake --execute "SELECT 1"
```

## 6. Production Checklist

### Before Deployment
- [ ] All credentials stored in Secrets Manager
- [ ] IAM policies configured for least privilege
- [ ] Secrets rotation policy defined
- [ ] Environment separation implemented
- [ ] CloudTrail logging enabled

### After Deployment
- [ ] Validate all credential connections
- [ ] Test data migration workflows
- [ ] Verify audit logging
- [ ] Document credential rotation procedures
- [ ] Set up monitoring alerts

### Regular Maintenance
- [ ] Review and rotate credentials quarterly
- [ ] Audit access logs monthly
- [ ] Update expired certificates
- [ ] Test disaster recovery procedures

## 7. Example: Complete Setup Workflow

```bash
# 1. Create credential files
cat > dev-secrets.tfvars << 'EOF'
snowflake_username = "migration_user"
snowflake_password = "SecurePass123!"
EOF

# 2. Deploy with credentials
./scripts/deploy-incremental.sh dev -var-file=dev-secrets.tfvars

# 3. Wait for cluster to start, then SSH to master node
aws emr describe-cluster --cluster-id j-XXXXXXXXXX

# 4. Validate setup
validate-credentials
validate-iceberg-setup
validate-trino-setup

# 5. Test data migration
trino-migrate list-catalogs
trino-migrate migrate-table snowflake.public.test_table glue.default.test_table

# 6. Clean up sensitive files
rm dev-secrets.tfvars
```

This comprehensive credentials system ensures secure, manageable access to all external data sources while maintaining best practices for production environments.