#!/bin/bash

# Spark Configuration for Iceberg Data Migration
# This script configures Spark with Iceberg libraries and optimizations for data migration workloads

set -e

# Use a location writable by hadoop user
LOG_FILE="/tmp/spark-iceberg-setup.log"
exec > >(tee -a $LOG_FILE) 2>&1

# Also copy log to standard location with sudo
trap 'sudo cp $LOG_FILE /var/log/spark-iceberg-setup.log 2>/dev/null || true' EXIT

echo "$(date): Starting Spark Iceberg configuration for data migration..."

# Install additional Iceberg libraries
sudo mkdir -p /usr/lib/spark/jars/iceberg
cd /usr/lib/spark/jars/iceberg

# Download Iceberg Spark runtime for Spark 3.5
ICEBERG_VERSION="1.4.2"
sudo wget -q https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-spark-runtime-3.5_2.12/$ICEBERG_VERSION/iceberg-spark-runtime-3.5_2.12-$ICEBERG_VERSION.jar

%{ if snowflake_account != "" ~}
# Download Snowflake connector for data migration
sudo wget -q https://repo1.maven.org/maven2/net/snowflake/snowflake-jdbc/3.14.3/snowflake-jdbc-3.14.3.jar
sudo wget -q https://repo1.maven.org/maven2/net/snowflake/spark-snowflake_2.12/2.12.0-spark_3.4/spark-snowflake_2.12-2.12.0-spark_3.4.jar
%{ endif ~}

%{ if glue_catalog_enabled ~}
# AWS Glue catalog additional configurations
sudo wget -q https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-aws/1.4.2/iceberg-aws-1.4.2.jar

# Create Glue catalog specific Spark configuration
sudo tee /etc/spark/conf/glue-catalog.conf > /dev/null <<EOF
# AWS Glue Catalog Configuration for Iceberg
spark.sql.catalog.glue_catalog=org.apache.iceberg.spark.SparkCatalog
spark.sql.catalog.glue_catalog.catalog-impl=org.apache.iceberg.aws.glue.GlueCatalog
spark.sql.catalog.glue_catalog.io-impl=org.apache.iceberg.aws.s3.S3FileIO
spark.sql.catalog.glue_catalog.warehouse=${iceberg_warehouse_location}
spark.sql.defaultCatalog=glue_catalog
EOF

echo "$(date): AWS Glue catalog configured for Iceberg"
%{ endif ~}

# Create data migration specific Spark configurations
sudo tee /etc/spark/conf/data-migration.conf > /dev/null <<EOF
# Spark Configuration for Data Migration Workloads

# Memory and performance optimizations
spark.sql.adaptive.enabled=true
spark.sql.adaptive.coalescePartitions.enabled=true
spark.sql.adaptive.advisoryPartitionSizeInBytes=128MB
spark.sql.adaptive.skewJoin.enabled=true

# Iceberg write optimizations
spark.sql.catalog.spark_catalog.io-impl=org.apache.iceberg.aws.s3.S3FileIO
spark.sql.iceberg.vectorization.enabled=true
spark.sql.iceberg.merge.mode=copy-on-write

# S3 optimizations for large data transfers
spark.hadoop.fs.s3a.multipart.size=134217728
spark.hadoop.fs.s3a.multipart.threshold=268435456
spark.hadoop.fs.s3a.fast.upload=true
spark.hadoop.fs.s3a.connection.maximum=200

# Kryo serialization for better performance
spark.serializer=org.apache.spark.serializer.KryoSerializer
spark.kryo.registrator=org.apache.spark.serializer.KryoRegistrator

# Dynamic allocation for variable workloads
spark.dynamicAllocation.enabled=true
spark.dynamicAllocation.minExecutors=2
spark.dynamicAllocation.maxExecutors=20
spark.dynamicAllocation.initialExecutors=4
EOF

%{ if snowflake_account != "" ~}
# Create Snowflake connection template
sudo tee /etc/spark/conf/snowflake-migration.conf > /dev/null <<EOF
# Snowflake Data Migration Configuration
# Usage in Spark: spark.conf.set("spark.sql.catalog.snowflake.account", "${snowflake_account}")

# Snowflake connection parameters
snowflake.account=${snowflake_account}
snowflake.warehouse=${snowflake_warehouse}

# Performance tuning for large data transfers
snowflake.session.keep_alive=true
snowflake.jdbc.streaming=true
snowflake.query.result.format=json
EOF

echo "$(date): Snowflake migration configuration created"
%{ endif ~}

# Create Iceberg maintenance utilities
sudo tee /usr/local/bin/iceberg-maintenance > /dev/null <<'EOF'
#!/usr/bin/env python3

"""
Iceberg Maintenance Utility
Quick utility for common Iceberg maintenance tasks
"""

import sys
from pyspark.sql import SparkSession

def create_spark_session(catalog_name="glue_catalog"):
    return SparkSession.builder \
        .appName("IcebergMaintenance") \
        .config("spark.sql.defaultCatalog", catalog_name) \
        .getOrCreate()

def expire_snapshots(table_name, days=7):
    """Expire old snapshots to free up storage"""
    spark = create_spark_session()
    spark.sql(f"CALL system.expire_snapshots('{table_name}', INTERVAL {days} DAYS)")
    print(f"Expired snapshots older than {days} days for {table_name}")

def rewrite_data_files(table_name, target_size="128MB"):
    """Rewrite small files to optimize read performance"""
    spark = create_spark_session()
    spark.sql(f"CALL system.rewrite_data_files('{table_name}', options => map('target-file-size-bytes', '{target_size}'))")
    print(f"Rewritten data files for {table_name}")

def remove_orphan_files(table_name, days=3):
    """Remove orphan files not referenced by any snapshots"""
    spark = create_spark_session()
    spark.sql(f"CALL system.remove_orphan_files(table => '{table_name}', older_than => INTERVAL {days} DAYS)")
    print(f"Removed orphan files older than {days} days for {table_name}")

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: iceberg-maintenance <operation> <table_name> [options]")
        print("Operations: expire_snapshots, rewrite_data_files, remove_orphan_files")
        sys.exit(1)

    operation = sys.argv[1]
    table_name = sys.argv[2]

    if operation == "expire_snapshots":
        days = int(sys.argv[3]) if len(sys.argv) > 3 else 7
        expire_snapshots(table_name, days)
    elif operation == "rewrite_data_files":
        target_size = sys.argv[3] if len(sys.argv) > 3 else "128MB"
        rewrite_data_files(table_name, target_size)
    elif operation == "remove_orphan_files":
        days = int(sys.argv[3]) if len(sys.argv) > 3 else 3
        remove_orphan_files(table_name, days)
    else:
        print(f"Unknown operation: {operation}")
        sys.exit(1)
EOF

sudo chmod +x /usr/local/bin/iceberg-maintenance

# Restart Spark services to pick up new configurations
sudo systemctl restart spark-history-server || sudo service spark-history-server restart || echo "Spark history server not running"

echo "$(date): Spark Iceberg configuration completed successfully"
echo "$(date): Iceberg maintenance utility installed at /usr/local/bin/iceberg-maintenance"

# Create validation script
sudo tee /usr/local/bin/validate-iceberg-setup > /dev/null <<'EOF'
#!/bin/bash
echo "Validating Iceberg setup..."

# Test Spark with Iceberg
spark-submit --class org.apache.spark.sql.catalyst.expressions.SparkVersion \
  --jars /usr/lib/spark/jars/iceberg/iceberg-spark-runtime-3.5_2.12-*.jar \
  /usr/lib/spark/examples/jars/spark-examples*.jar 2>/dev/null

if [ $? -eq 0 ]; then
    echo "[OK] Spark with Iceberg libraries loaded successfully"
else
    echo "[ERROR] Failed to load Spark with Iceberg libraries"
fi

# Test AWS Glue catalog connectivity
%{ if glue_catalog_enabled ~}
aws glue get-databases --output table >/dev/null 2>&1
if [ $? -eq 0 ]; then
    echo "[OK] AWS Glue catalog connectivity verified"
else
    echo "[ERROR] Failed to connect to AWS Glue catalog"
fi
%{ endif ~}

echo "Iceberg setup validation completed"
EOF

sudo chmod +x /usr/local/bin/validate-iceberg-setup

echo "$(date): Setup validation script created at /usr/local/bin/validate-iceberg-setup"
echo "$(date): Run 'validate-iceberg-setup' to verify the installation"