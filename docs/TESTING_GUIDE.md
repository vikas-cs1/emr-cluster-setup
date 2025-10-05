# EMR Cluster Testing Guide

This guide provides step-by-step instructions to test the deployed EMR cluster components.

---

## Prerequisites

### 1. Get Cluster Information

After deployment completes, get the cluster details:

```powershell
# Get EMR cluster ID
cd terraform
terraform output emr_cluster_id

# Get EMR master node DNS
terraform output emr_master_public_dns

# Get Trino UI URL
terraform output trino_ui_url
```

Or check the `deployed-resources.txt` file:
```powershell
cat ..\deployed-resources.txt
```

### 2. SSH Access

```bash
# SSH to the EMR master node
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>
```

---

## Test 1: External Hive Metastore (ECS)

### Step 1: Verify Hive Metastore Service is Running

**From your local machine:**

```powershell
# Check ECS service status
aws ecs list-services --cluster <cluster-name> --region ap-southeast-1

# Check running tasks
aws ecs list-tasks --cluster <cluster-name> --region ap-southeast-1

# Get Hive Metastore endpoint (ALB DNS)
cd terraform
terraform output hive_metastore_uri
```

### Step 2: Test Hive Metastore Connection from EMR

**SSH to EMR master node:**

```bash
# Connect to EMR
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>

# Check if Hive Metastore URI is configured
beeline -u "jdbc:hive2://localhost:10000" -e "SET hive.metastore.uris;"

# Should show: thrift://<alb-dns>:9083
```

### Step 3: Create Test Database and Table in Hive

```bash
# Open Hive CLI
hive

# Create test database
CREATE DATABASE test_hive_external;

# Use the database
USE test_hive_external;

# Create a test table
CREATE TABLE employees (
    id INT,
    name STRING,
    department STRING,
    salary DECIMAL(10,2)
)
STORED AS PARQUET;

# Insert test data
INSERT INTO employees VALUES
(1, 'Alice', 'Engineering', 95000.00),
(2, 'Bob', 'Sales', 75000.00),
(3, 'Charlie', 'Engineering', 85000.00);

# Query the data
SELECT * FROM employees;

# Show tables
SHOW TABLES;

# Exit Hive
exit;
```

### Step 4: Verify Data in External Hive Metastore

```bash
# Connect to Beeline (uses external metastore)
beeline -u "jdbc:hive2://localhost:10000"

# List databases
SHOW DATABASES;

# You should see 'test_hive_external'

# Query the table
USE test_hive_external;
SELECT department, AVG(salary) as avg_salary
FROM employees
GROUP BY department;

# Exit
!quit
```

### Step 5: Verify Metadata Persistence in RDS

**Check that metadata is stored in RDS (optional):**

```powershell
# From local machine - connect to RDS
aws rds describe-db-instances --region ap-southeast-1 --query "DBInstances[?contains(DBInstanceIdentifier,'hive')].Endpoint.Address"

# If you have psql client:
psql -h <rds-endpoint> -U hiveuser -d hivemetastore

# List tables (in psql)
\dt

# Should see Hive metastore tables like: DBS, TBLS, COLUMNS_V2, etc.
```

---

## Test 2: Trino

### Step 1: Access Trino Web UI

**From your browser:**

1. Get Trino UI URL:
   ```powershell
   cd terraform
   terraform output trino_ui_url
   ```

2. Open in browser: `https://<emr-master-dns>:8443`
   - **Note**: You may get a certificate warning (self-signed cert) - click "Advanced" and proceed
   - No authentication required for dev environment

3. Verify the UI shows:
   - Cluster status
   - Active queries
   - Workers connected

### Step 2: Connect to Trino CLI

**SSH to EMR master node:**

```bash
# Connect via SSH
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>

# Start Trino CLI
trino
```

### Step 3: Explore Catalogs

```sql
-- Show all configured catalogs
SHOW CATALOGS;

-- Expected output:
-- - glue (AWS Glue Data Catalog)
-- - hive (External Hive Metastore)
-- - snowflake (if configured)
-- - system
-- - memory

-- Show schemas in Glue catalog
SHOW SCHEMAS IN glue;

-- Show schemas in Hive catalog
SHOW SCHEMAS IN hive;
```

### Step 4: Test AWS Glue Catalog

```sql
-- Create a test database in Glue
CREATE SCHEMA IF NOT EXISTS glue.test_trino;

-- Create an Iceberg table
CREATE TABLE glue.test_trino.orders (
    order_id BIGINT,
    customer_id BIGINT,
    order_date DATE,
    amount DECIMAL(10,2),
    status VARCHAR
)
WITH (
    format = 'PARQUET',
    table_type = 'ICEBERG'
);

-- Insert test data
INSERT INTO glue.test_trino.orders VALUES
(1, 101, DATE '2024-01-15', 250.00, 'completed'),
(2, 102, DATE '2024-01-16', 150.50, 'pending'),
(3, 103, DATE '2024-01-16', 300.75, 'completed'),
(4, 101, DATE '2024-01-17', 200.00, 'completed');

-- Query the data
SELECT * FROM glue.test_trino.orders;

-- Aggregate query
SELECT
    status,
    COUNT(*) as order_count,
    SUM(amount) as total_amount
FROM glue.test_trino.orders
GROUP BY status;
```

### Step 5: Test Hive Catalog Integration

```sql
-- Query the Hive table we created earlier
SELECT * FROM hive.test_hive_external.employees;

-- Cross-catalog query (Hive + Glue)
SELECT
    h.department,
    COUNT(DISTINCT g.customer_id) as customer_count,
    AVG(h.salary) as avg_salary
FROM hive.test_hive_external.employees h
CROSS JOIN glue.test_trino.orders g
GROUP BY h.department;
```

### Step 6: Test Iceberg Table Features

```sql
-- View Iceberg table metadata
SELECT * FROM glue.test_trino."orders$snapshots";

-- View Iceberg table history
SELECT * FROM glue.test_trino."orders$history";

-- View Iceberg table files
SELECT * FROM glue.test_trino."orders$files";

-- Time travel query (if you have snapshots)
SELECT * FROM glue.test_trino.orders
FOR VERSION AS OF <snapshot-id>;

-- Update data (Iceberg supports updates)
UPDATE glue.test_trino.orders
SET status = 'completed'
WHERE order_id = 2;

-- Verify update
SELECT * FROM glue.test_trino.orders WHERE order_id = 2;
```

### Step 7: Test Performance Queries

```sql
-- Create a larger test dataset
CREATE TABLE glue.test_trino.sales AS
SELECT
    ROW_NUMBER() OVER () as sale_id,
    CAST(RANDOM() * 1000 AS BIGINT) as customer_id,
    DATE '2024-01-01' + CAST(RANDOM() * 365 AS INTEGER) * INTERVAL '1' DAY as sale_date,
    CAST(RANDOM() * 1000 AS DECIMAL(10,2)) as amount,
    CASE WHEN RANDOM() < 0.5 THEN 'online' ELSE 'store' END as channel
FROM UNNEST(SEQUENCE(1, 10000));

-- Run analytical query
SELECT
    channel,
    DATE_TRUNC('month', sale_date) as month,
    COUNT(*) as transaction_count,
    SUM(amount) as total_sales,
    AVG(amount) as avg_sale
FROM glue.test_trino.sales
GROUP BY channel, DATE_TRUNC('month', sale_date)
ORDER BY month, channel;

-- Check query execution stats
SELECT
    query_id,
    state,
    elapsed_time,
    total_rows,
    total_bytes
FROM system.runtime.queries
WHERE query LIKE '%sales%'
ORDER BY create_time DESC
LIMIT 5;
```

### Step 8: Test Snowflake Connector (if credentials configured)

```sql
-- Show Snowflake schemas
SHOW SCHEMAS IN snowflake;

-- Query Snowflake table
SELECT * FROM snowflake.public.<your-table> LIMIT 10;

-- Join Snowflake data with Iceberg data
SELECT
    s.column1,
    i.order_id,
    i.amount
FROM snowflake.public.<your-table> s
JOIN glue.test_trino.orders i ON s.id = i.customer_id;
```

---

## Test 3: Spark with Iceberg

### Step 1: Start Spark Shell

```bash
# SSH to EMR master
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>

# Start Spark Shell with Iceberg
spark-shell
```

### Step 2: Create Iceberg Table with Spark

```scala
// Configure Spark for Iceberg
spark.conf.set("spark.sql.catalog.glue_catalog", "org.apache.iceberg.spark.SparkCatalog")
spark.conf.set("spark.sql.catalog.glue_catalog.warehouse", "s3://<bucket-name>/warehouse/")
spark.conf.set("spark.sql.catalog.glue_catalog.catalog-impl", "org.apache.iceberg.aws.glue.GlueCatalog")

// Create DataFrame
val data = Seq(
  (1, "Product A", 100, 29.99),
  (2, "Product B", 200, 49.99),
  (3, "Product C", 150, 39.99)
).toDF("product_id", "product_name", "quantity", "price")

// Write as Iceberg table
data.writeTo("glue_catalog.test_trino.products")
  .using("iceberg")
  .create()

// Read back
spark.read.table("glue_catalog.test_trino.products").show()

// Exit Spark
:quit
```

### Step 3: Run Spark SQL

```bash
# Start Spark SQL
spark-sql

-- Query Iceberg table
SELECT * FROM glue_catalog.test_trino.products;

-- Aggregate query
SELECT
    COUNT(*) as product_count,
    SUM(quantity) as total_quantity,
    AVG(price) as avg_price
FROM glue_catalog.test_trino.products;

-- Exit
exit;
```

---

## Test 4: Verify Auto-Scaling (Optional)

### Generate Load to Trigger Auto-Scaling

```bash
# SSH to EMR master
ssh -i ambari-emr-dev-key.pem hadoop@<emr-master-dns>

# Run a memory-intensive Spark job
spark-submit \
  --class org.apache.spark.examples.SparkPi \
  --master yarn \
  --deploy-mode cluster \
  --driver-memory 2g \
  --executor-memory 4g \
  --num-executors 10 \
  /usr/lib/spark/examples/jars/spark-examples.jar 10000
```

### Monitor Auto-Scaling

**From AWS Console:**
1. Go to EMR Console
2. Select your cluster
3. Click "Hardware" tab
4. Watch the "Task" instance group
5. Should scale from 0 to 2+ instances when memory is low

**Or via CLI:**
```powershell
# Check current instance group sizes
aws emr list-instance-groups --cluster-id <cluster-id> --region ap-southeast-1
```

---

## Test 5: Verify S3 Data Location

```bash
# Check S3 warehouse location
aws s3 ls s3://<bucket-name>/warehouse/ --recursive

# Should see directories like:
# warehouse/test_trino.db/orders/
# warehouse/test_trino.db/sales/
# warehouse/test_trino.db/products/
```

---

## Test Results Checklist

Use this checklist to verify all components:

### Hive External Metastore
- [ ] ECS service is running
- [ ] Can connect to Hive CLI
- [ ] Can create database and tables
- [ ] Data persists in external metastore
- [ ] Can query via Beeline

### Trino
- [ ] Web UI is accessible (port 8443)
- [ ] Can connect via Trino CLI
- [ ] All catalogs are visible (glue, hive, snowflake)
- [ ] Can create Iceberg tables in Glue catalog
- [ ] Can query Hive tables via Trino
- [ ] Cross-catalog queries work
- [ ] Iceberg time-travel queries work

### Spark with Iceberg
- [ ] Spark shell starts with Iceberg configured
- [ ] Can create Iceberg tables via Spark
- [ ] Can read Iceberg tables
- [ ] Spark SQL queries work

### Integration
- [ ] Data written by Hive is visible in Trino
- [ ] Data written by Spark is visible in Trino
- [ ] Data written by Trino is visible in Spark
- [ ] S3 warehouse directory structure is correct

### Auto-Scaling (Optional)
- [ ] Task instances scale out under load
- [ ] Task instances scale in when idle
- [ ] CloudWatch metrics are being collected

---

## Troubleshooting

### Hive Metastore Connection Issues

```bash
# Check Hive Metastore URI configuration
grep -r "hive.metastore.uris" /etc/hive/conf/

# Test network connectivity to ALB
telnet <alb-dns> 9083

# Check ECS logs
aws logs tail /ecs/hive-metastore --region ap-southeast-1 --follow
```

### Trino Issues

```bash
# Check Trino server logs
sudo tail -f /var/log/trino/server.log

# Check Trino launcher logs
sudo tail -f /var/log/trino/launcher.log

# Restart Trino (if needed)
sudo systemctl restart trino-server
```

### Spark Issues

```bash
# Check Spark History Server
# Browser: http://<emr-master-dns>:18080

# Check YARN logs
yarn logs -applicationId <app-id>
```

---

## Performance Benchmarks

Record your test results:

| Test | Query Type | Execution Time | Rows Processed | Notes |
|------|------------|----------------|----------------|-------|
| Trino - Iceberg Select | Simple SELECT | ___ ms | ___ | |
| Trino - Cross-catalog JOIN | JOIN | ___ ms | ___ | |
| Spark - Iceberg Write | INSERT | ___ ms | ___ | |
| Hive - Aggregate Query | GROUP BY | ___ ms | ___ | |

---

## Cleanup Test Data

After testing, clean up test data:

```sql
-- In Trino CLI
DROP TABLE IF EXISTS glue.test_trino.orders;
DROP TABLE IF EXISTS glue.test_trino.sales;
DROP TABLE IF EXISTS glue.test_trino.products;
DROP SCHEMA IF EXISTS glue.test_trino;

DROP TABLE IF EXISTS hive.test_hive_external.employees;
DROP SCHEMA IF EXISTS hive.test_hive_external;
```

---

## Next Steps

After successful testing:

1. **Configure Production Settings**
   - Enable LDAP authentication
   - Configure Apache Ranger for authorization
   - Set up monitoring dashboards
   - Configure backup policies

2. **Start Data Migration**
   - Use the Iceberg Maintenance Toolkit
   - Follow the DATA_MIGRATION_GUIDE.md
   - Monitor cluster performance

3. **Set Up Monitoring**
   - Configure CloudWatch alarms
   - Set up log aggregation
   - Create custom dashboards

---

**Testing completed on**: _________
**Tested by**: _________
**All tests passed**: ☐ Yes ☐ No
**Issues found**: _________
