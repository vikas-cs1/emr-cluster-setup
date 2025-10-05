# Data Migration and Iceberg Maintenance EMR Guide

This guide covers the complete setup and operation of an EMR cluster specifically designed for **data migration from external warehouses to Apache Iceberg** and **Iceberg table maintenance operations**.

## Architecture Overview

### Primary Use Cases
1. **Data Migration**: Migrate data from Snowflake (and other sources) to Apache Iceberg tables
2. **Iceberg Maintenance**: Perform table optimization, snapshot management, and file cleanup
3. **Multi-Catalog Operations**: Support progressive catalog adoption (Glue → Hive → Polaris)

### Base Configuration
- **Single AZ Deployment**: Cost-optimized for development/testing
- **EMR 7.0.0**: Latest release with Spark 3.5 support
- **Core Applications**: Spark, Trino, Hadoop (minimal footprint)
- **Primary Catalog**: AWS Glue (with Iceberg support)
- **Elastic Scaling**: Auto-scaling task nodes for variable workloads

## Feature Progression

### Phase 1: Base Data Migration (Always Enabled)
```bash
./scripts/deploy-incremental.sh dev
```

**Includes:**
- AWS Glue catalog with Iceberg support
- Spark 3.5 with Iceberg optimizations
- Snowflake connector for data migration
- Trino multi-catalog support
- Comprehensive Iceberg maintenance toolkit

**Validation:**
```bash
# SSH to EMR master node
validate-iceberg-setup      # Verify Iceberg configuration
validate-trino-setup        # Verify Trino catalogs
trino-migrate list-catalogs # Show available catalogs
```

### Phase 2: Add External Hive Catalog
```bash
./scripts/deploy-incremental.sh dev hive_catalog
```

**Adds:**
- External Hive Metastore on ECS Fargate
- PostgreSQL RDS backend
- Hive catalog in Trino
- Cross-catalog query capabilities

**Validation:**
```sql
-- In Trino
SHOW CATALOGS;  -- Should show: glue, hive, snowflake, memory, system
SELECT * FROM hive.default.test_table;
```

### Phase 3: Add Polaris Catalog
```bash
./scripts/deploy-incremental.sh dev hive_catalog,polaris_catalog
```

**Adds:**
- Polaris REST catalog support
- Advanced Iceberg table governance
- Centralized metadata management

### Phase 4: Production Authentication
```bash
./scripts/deploy-incremental.sh prod hive_catalog,polaris_catalog,ldap_auth,ranger_auth
```

**Adds:**
- LDAP authentication for Trino
- Apache Ranger authorization
- Fine-grained access control
- Audit logging

## Data Migration Workflows

### 1. Snowflake to Iceberg Migration

#### Using Spark (Recommended for large datasets)
```python
# Download the toolkit
aws s3 cp s3://your-bucket/scripts/iceberg-maintenance-toolkit.py .

# Run migration
python iceberg-maintenance-toolkit.py migrate \
  --source "public.large_table" \
  --target "migrated_large_table" \
  --partitions "year,month" \
  --batch-size 500000
```

#### Using Trino (Recommended for smaller datasets)
```sql
-- Create Iceberg table from Snowflake data
CREATE TABLE glue.default.customers AS
SELECT * FROM snowflake.public.customers;

-- Verify migration
SELECT
    'Snowflake' as source, COUNT(*) as rows
FROM snowflake.public.customers
UNION ALL
SELECT
    'Iceberg' as source, COUNT(*) as rows
FROM glue.default.customers;
```

#### Using Helper Commands
```bash
# List available tables
trino-migrate list-tables snowflake.public
trino-migrate list-tables glue.default

# Describe table schema
trino-migrate describe-table snowflake.public.customers

# Migrate with verification
trino-migrate migrate-table snowflake.public.customers glue.default.customers
```

### 2. Schema Evolution During Migration
```sql
-- Add new columns during migration
CREATE TABLE glue.default.customers_v2 (
  id BIGINT,
  name VARCHAR,
  email VARCHAR,
  created_at TIMESTAMP,
  updated_at TIMESTAMP  -- New column
) WITH (
  format = 'PARQUET',
  partitioning = ARRAY['year(created_at)']
);

-- Migrate with transformation
INSERT INTO glue.default.customers_v2
SELECT
  id,
  name,
  email,
  created_at,
  CURRENT_TIMESTAMP as updated_at
FROM snowflake.public.customers;
```

## Iceberg Maintenance Operations

### 1. Comprehensive Maintenance Toolkit

The Iceberg Maintenance Toolkit provides automated operations:

```bash
# Run full maintenance on a table
python iceberg-maintenance-toolkit.py maintenance large_table

# Individual operations
python iceberg-maintenance-toolkit.py optimize large_table --target-size 256MB
python iceberg-maintenance-toolkit.py expire large_table --days 30
python iceberg-maintenance-toolkit.py orphans large_table --days 7
python iceberg-maintenance-toolkit.py analyze large_table
```

### 2. Performance Optimization

#### File Optimization
```sql
-- Trino: Rewrite small files
CALL glue.system.rewrite_data_files('default.table_name');

-- Trino: Rewrite with target size
CALL glue.system.rewrite_data_files(
  table => 'default.table_name',
  options => map('target-file-size-bytes', '134217728')  -- 128MB
);
```

#### Snapshot Management
```sql
-- Expire old snapshots (keep 7 days)
CALL glue.system.expire_snapshots('default.table_name', INTERVAL '7' DAY);

-- Remove orphan files
CALL glue.system.remove_orphan_files('default.table_name');
```

### 3. Automated Maintenance Scheduling

Create a maintenance workflow using EMR Steps:

```json
{
  "Name": "IcebergMaintenance",
  "ActionOnFailure": "CONTINUE",
  "HadoopJarStep": {
    "Jar": "command-runner.jar",
    "Args": [
      "python3",
      "/usr/local/bin/iceberg-maintenance-toolkit.py",
      "maintenance",
      "large_table"
    ]
  }
}
```

## Multi-Catalog Query Patterns

### Cross-Catalog Data Integration
```sql
-- Join data across catalogs
SELECT
  s.customer_id,
  s.order_date,
  i.total_amount
FROM snowflake.sales.orders s
JOIN glue.default.invoices i
  ON s.order_id = i.order_id
WHERE s.order_date >= DATE '2024-01-01';
```

### Catalog-Specific Operations
```sql
-- Glue catalog: Time travel
SELECT * FROM glue.default.events
FOR TIMESTAMP AS OF TIMESTAMP '2024-01-01 10:00:00';

-- Hive catalog: Traditional Hive operations
SELECT * FROM hive.warehouse.legacy_table;

-- Memory catalog: Temporary calculations
WITH temp_data AS (
  SELECT customer_id, SUM(amount) as total
  FROM glue.default.transactions
  GROUP BY customer_id
)
SELECT * FROM temp_data WHERE total > 10000;
```

## Performance Monitoring

### 1. Cluster Metrics
```bash
# Monitor EMR cluster health
aws emr describe-cluster --cluster-id j-XXXXXXXXXX

# Monitor Spark jobs
curl http://EMR_MASTER_DNS:18080  # Spark History Server

# Monitor Trino queries
curl http://EMR_MASTER_DNS:8443   # Trino Web UI
```

### 2. Table Performance Analysis
```sql
-- Analyze table statistics
SELECT
  file_path,
  file_format,
  record_count,
  file_size_in_bytes,
  file_size_in_bytes / record_count as avg_record_size
FROM glue.default.table_name.files
ORDER BY file_size_in_bytes DESC
LIMIT 20;

-- Check partition distribution
SELECT
  partition,
  COUNT(*) as file_count,
  SUM(file_size_in_bytes) as total_size,
  AVG(file_size_in_bytes) as avg_file_size
FROM glue.default.table_name.files
GROUP BY partition
ORDER BY total_size DESC;
```

### 3. Query Performance
```sql
-- Monitor long-running queries
SELECT
  query_id,
  state,
  query,
  started,
  elapsed_time,
  queued_time
FROM system.runtime.queries
WHERE state = 'RUNNING'
  AND elapsed_time > INTERVAL '5' MINUTE
ORDER BY elapsed_time DESC;
```

## Production Best Practices

### 1. Security Configuration
```bash
# Deploy with full security
./scripts/deploy-incremental.sh prod hive_catalog,ldap_auth,ranger_auth

# Use AWS Secrets Manager for credentials
aws secretsmanager create-secret \
  --name "emr/snowflake/credentials" \
  --secret-string '{"username":"user","password":"pass"}'
```

### 2. Cost Optimization
- Use task nodes with Spot instances for large migrations
- Enable auto-termination for idle clusters
- Schedule maintenance operations during off-peak hours
- Use S3 Intelligent Tiering for Iceberg data

### 3. Data Governance
- Implement table naming conventions
- Use Iceberg table properties for metadata
- Set up automated data quality checks
- Monitor data lineage across catalogs

### 4. Backup and Recovery
```sql
-- Create table snapshots before major operations
CREATE TABLE glue.default.table_backup AS
SELECT * FROM glue.default.table_name;

-- Export table metadata
CALL glue.system.export_table_metadata('default.table_name');
```

## Troubleshooting

### Common Issues

#### 1. Migration Failures
```bash
# Check EMR step logs
aws emr describe-step --cluster-id j-XXXXXXXXXX --step-id s-XXXXXXXXXX

# Check Spark driver logs
sudo tail -f /mnt/var/log/spark/spark-driver.log

# Check application logs
sudo tail -f /mnt/var/log/applications/
```

#### 2. Catalog Connectivity
```bash
# Test AWS Glue connectivity
aws glue get-databases --region us-east-1

# Test Snowflake connectivity
python -c "
import snowflake.connector
conn = snowflake.connector.connect(
    user='YOUR_USER',
    password='YOUR_PASS',
    account='YOUR_ACCOUNT'
)
print('Connected successfully')
"
```

#### 3. Performance Issues
```sql
-- Check for small files
SELECT COUNT(*) as file_count,
       AVG(file_size_in_bytes/1024/1024) as avg_size_mb
FROM glue.default.problem_table.files;

-- Check query execution
EXPLAIN (TYPE DISTRIBUTED)
SELECT * FROM glue.default.large_table WHERE date_col = '2024-01-01';
```

### Emergency Procedures

#### 1. Stop Runaway Queries
```sql
-- Kill specific query
KILL QUERY '20240101_123456_00000_abcde';

-- List all running queries
SELECT query_id, state, query FROM system.runtime.queries WHERE state = 'RUNNING';
```

#### 2. Rollback Bad Migration
```sql
-- Restore from snapshot
CREATE OR REPLACE TABLE glue.default.table_name AS
SELECT * FROM glue.default.table_name FOR TIMESTAMP AS OF TIMESTAMP '2024-01-01 09:00:00';
```

#### 3. Emergency Cluster Shutdown
```bash
# Terminate EMR cluster
aws emr terminate-clusters --cluster-ids j-XXXXXXXXXX

# Clean up resources
terraform destroy -target=module.emr_data_migration
```

## Support and Monitoring

### Health Check Commands
```bash
validate-iceberg-setup      # Verify Iceberg setup
validate-trino-setup        # Verify Trino catalogs
iceberg-maintenance list    # List all tables
```

### Log Locations
- EMR Bootstrap: `/var/log/spark-iceberg-setup.log`
- EMR Bootstrap: `/var/log/trino-catalog-setup.log`
- Spark Driver: `/mnt/var/log/spark/spark-driver.log`
- Trino: `/var/log/trino/server.log`
- System: `/var/log/messages`

This guide provides comprehensive coverage of data migration and Iceberg maintenance operations on your EMR cluster. For additional support, refer to the individual component documentation and AWS EMR best practices.