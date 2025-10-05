#!/bin/bash

# Trino Catalog Configuration for Data Migration and Multi-Catalog Support
# This script configures Trino with multiple catalogs: Glue (primary), Hive (optional), Polaris (optional), Snowflake

set -e

# Use a location writable by hadoop user
LOG_FILE="/tmp/trino-catalog-setup.log"
exec > >(tee -a $LOG_FILE) 2>&1

# Also copy log to standard location with sudo
trap 'sudo cp $LOG_FILE /var/log/trino-catalog-setup.log 2>/dev/null || true' EXIT

echo "$(date): Starting Trino catalog configuration..."

TRINO_CATALOG_DIR="/etc/trino/catalog"
sudo mkdir -p $TRINO_CATALOG_DIR

%{ if glue_catalog_enabled ~}
# Configure AWS Glue Catalog (Primary)
sudo tee $TRINO_CATALOG_DIR/glue.properties > /dev/null <<EOF
# AWS Glue Catalog - Primary catalog for Iceberg tables
connector.name=iceberg
iceberg.catalog.type=glue
hive.metastore.glue.region=${AWS_DEFAULT_REGION}
iceberg.file-format=parquet
iceberg.compression-codec=snappy

# Performance optimizations
hive.s3.streaming.enabled=true
hive.s3.max-connections=500
hive.s3.max-error-retries=10

# Security configurations
hive.s3.sse.enabled=true
hive.s3.encryption-materials-provider=SOFTWARE

# Write optimizations
iceberg.writer-sort-buffer-size=128MB
iceberg.minimum-assigned-split-weight=0.05
EOF

echo "$(date): AWS Glue catalog configured as primary Iceberg catalog"
%{ endif ~}

%{ if hive_catalog_enabled ~}
# Configure Hive Metastore Catalog (External)
sudo tee $TRINO_CATALOG_DIR/hive.properties > /dev/null <<EOF
# External Hive Metastore Catalog
connector.name=hive
hive.metastore.uri=${hive_metastore_uri}
hive.allow-drop-table=true
hive.allow-rename-table=true
hive.allow-add-column=true
hive.allow-drop-column=true

# S3 Configuration
hive.s3.aws-access-key=$${AWS_ACCESS_KEY_ID}
hive.s3.aws-secret-key=$${AWS_SECRET_ACCESS_KEY}
hive.s3.endpoint=s3.amazonaws.com
hive.s3.ssl.enabled=true

# Performance settings
hive.metastore.thrift.client.connect-timeout=10s
hive.metastore.thrift.client.read-timeout=10s
hive.split-loader-concurrency=16
EOF

echo "$(date): External Hive Metastore catalog configured"
%{ endif ~}

%{ if polaris_catalog_enabled ~}
# Configure Polaris Catalog (Future)
sudo tee $TRINO_CATALOG_DIR/polaris.properties > /dev/null <<EOF
# Polaris Catalog Configuration
connector.name=iceberg
iceberg.catalog.type=rest
iceberg.rest-catalog.uri=$${POLARIS_URI}
iceberg.rest-catalog.security=OAUTH2
iceberg.rest-catalog.oauth2.token-endpoint=$${POLARIS_TOKEN_ENDPOINT}
iceberg.rest-catalog.oauth2.client-id=$${POLARIS_CLIENT_ID}
iceberg.rest-catalog.oauth2.client-secret=$${POLARIS_CLIENT_SECRET}

# Performance settings
iceberg.query-partition-filter-required=true
iceberg.projection-pushdown-enabled=true
EOF

echo "$(date): Polaris catalog configured"
%{ endif ~}

%{ if snowflake_config != null && snowflake_config.account != "" ~}
# Configure Snowflake Catalog for Migration
sudo tee $TRINO_CATALOG_DIR/snowflake.properties > /dev/null <<EOF
# Snowflake Catalog for Data Migration
connector.name=snowflake
connection-url=jdbc:snowflake://${snowflake_config.account}.snowflakecomputing.com/
connection-user=$${SNOWFLAKE_USER}
connection-password=$${SNOWFLAKE_PASSWORD}

# Default database and schema
snowflake.database=${snowflake_config.database}
snowflake.schema=${snowflake_config.schema}
snowflake.warehouse=${snowflake_config.warehouse}

# Performance and connection settings
snowflake.jdbc.query-timeout=0
snowflake.jdbc.login-timeout=300
snowflake.max-connections=50
snowflake.connection-timeout=10s

# Pushdown optimizations
snowflake.pushdown.enabled=true
snowflake.aggregate-pushdown.enabled=true
snowflake.join-pushdown.enabled=true
EOF

echo "$(date): Snowflake catalog configured for data migration"
%{ endif ~}

# Configure Memory Connector for temporary tables and testing
sudo tee $TRINO_CATALOG_DIR/memory.properties > /dev/null <<EOF
# Memory catalog for temporary tables and testing
connector.name=memory
memory.max-data-per-node=128MB
EOF

# Configure System catalog enhancements
sudo tee $TRINO_CATALOG_DIR/system.properties > /dev/null <<EOF
# System catalog with additional metadata
connector.name=system
EOF

# Create Trino coordinator configuration optimized for data migration workloads
sudo tee /etc/trino/config.properties > /dev/null <<EOF
# Trino Configuration for Data Migration Workloads
coordinator=true
node-scheduler.include-coordinator=false
http-server.http.port=8443
http-server.https.enabled=false
discovery.uri=http://localhost:8443

# Memory settings optimized for large data processing
query.max-memory=50GB
query.max-memory-per-node=8GB
query.max-total-memory-per-node=10GB
memory.heap-headroom-per-node=2GB

# Query execution settings
query.max-run-time=24h
query.max-execution-time=23h
query.max-planning-time=10m

# Spilling for large joins and aggregations
spill-enabled=true
spiller-spill-path=/tmp/trino-spill
spiller-max-used-space-threshold=0.9

# Task settings for data migration
task.concurrency=16
task.http-response-threads=200
task.http-timeout-threads=10
task.share-index-loading=true

# Exchange settings for large result sets
exchange.http-client.max-connections=1000
exchange.http-client.max-connections-per-server=200
exchange.http-client.connect-timeout=10s
exchange.http-client.idle-timeout=30s

# Writer settings for Iceberg
writer-min-size=32MB
writer-max-size=128MB

# Security (will be enhanced with LDAP later)
# Using INSECURE for initial setup - can be changed to PASSWORD/LDAP later
http-server.authentication.type=INSECURE
http-server.process-forwarded=true
EOF

# Create JVM configuration for large workloads
sudo tee /etc/trino/jvm.config > /dev/null <<EOF
# JVM Configuration for Trino Data Migration Workloads
-server
-Xmx8G
-XX:InitialRAMPercentage=80
-XX:MaxRAMPercentage=80
-XX:G1HeapRegionSize=32M
-XX:+ExplicitGCInvokesConcurrent
-XX:+HeapDumpOnOutOfMemoryError
-XX:+UseG1GC
-XX:+UseGCOverheadLimit
-Djdk.attach.allowAttachSelf=true
-Djdk.nio.maxCachedBufferSize=2000000
-XX:+UnlockDiagnosticVMOptions
-XX:+UseAESCTRIntrinsics
-Dfile.encoding=UTF-8
-Dhive.config.resources=/etc/hadoop/conf/core-site.xml,/etc/hadoop/conf/hdfs-site.xml
EOF

# Create log configuration
sudo tee /etc/trino/log.properties > /dev/null <<EOF
# Trino Logging Configuration
io.trino=INFO
io.trino.server.PluginManager=DEBUG
io.trino.server.security=DEBUG

# Data migration specific logging
io.trino.plugin.iceberg=INFO
io.trino.plugin.hive=INFO
io.trino.plugin.snowflake=INFO

# Performance monitoring
io.trino.execution.scheduler=INFO
io.trino.execution.SqlTaskManager=INFO
io.trino.memory=INFO
EOF

# Create data migration helper queries
sudo tee /usr/local/bin/trino-migration-queries.sql > /dev/null <<EOF
-- Trino Data Migration Helper Queries
-- Usage: trino --file=/usr/local/bin/trino-migration-queries.sql

-- Show all available catalogs
SHOW CATALOGS;

-- Show Iceberg tables in Glue catalog
SHOW TABLES FROM glue.default;

%{ if snowflake_config != null && snowflake_config.account != "" ~}
-- Show Snowflake databases and schemas
SHOW SCHEMAS FROM snowflake;

-- Example: Migrate data from Snowflake to Iceberg
-- CREATE TABLE glue.default.migrated_table AS
-- SELECT * FROM snowflake.${snowflake_config.schema}.source_table;
%{ endif ~}

-- Iceberg table maintenance queries
-- CALL glue.system.expire_snapshots('default.table_name', INTERVAL '7' DAY);
-- CALL glue.system.rewrite_data_files('default.table_name');
-- CALL glue.system.remove_orphan_files('default.table_name');

-- Performance monitoring queries
SELECT
  query_id,
  state,
  query,
  started,
  "end",
  elapsed_time,
  execution_time,
  queued_time
FROM system.runtime.queries
WHERE created > current_timestamp - INTERVAL '1' HOUR
ORDER BY started DESC;
EOF

# Create Trino CLI wrapper for common migration tasks
sudo tee /usr/local/bin/trino-migrate > /dev/null <<'EOF'
#!/bin/bash

# Trino Data Migration Helper Script
# Usage: trino-migrate <command> [options]

set -e

TRINO_CLI="/usr/lib/trino/bin/trino"
TRINO_SERVER="localhost:8443"

case "$1" in
    "list-catalogs")
        echo "Available catalogs:"
        $TRINO_CLI --server $TRINO_SERVER --execute "SHOW CATALOGS;"
        ;;
    "list-tables")
        if [ -z "$2" ]; then
            echo "Usage: trino-migrate list-tables <catalog.schema>"
            exit 1
        fi
        echo "Tables in $2:"
        $TRINO_CLI --server $TRINO_SERVER --execute "SHOW TABLES FROM $2;"
        ;;
    "describe-table")
        if [ -z "$2" ]; then
            echo "Usage: trino-migrate describe-table <catalog.schema.table>"
            exit 1
        fi
        echo "Schema for $2:"
        $TRINO_CLI --server $TRINO_SERVER --execute "DESCRIBE $2;"
        ;;
    "migrate-table")
        if [ -z "$3" ]; then
            echo "Usage: trino-migrate migrate-table <source_table> <target_table>"
            echo "Example: trino-migrate migrate-table snowflake.schema.table glue.default.table"
            exit 1
        fi
        echo "Migrating $2 to $3..."
        $TRINO_CLI --server $TRINO_SERVER --execute "CREATE TABLE $3 AS SELECT * FROM $2;"
        echo "Migration completed. Verifying row count..."
        $TRINO_CLI --server $TRINO_SERVER --execute "SELECT 'Source' as source, COUNT(*) as rows FROM $2 UNION ALL SELECT 'Target' as source, COUNT(*) as rows FROM $3;"
        ;;
    "maintenance")
        if [ -z "$3" ]; then
            echo "Usage: trino-migrate maintenance <operation> <table>"
            echo "Operations: expire_snapshots, rewrite_data_files, remove_orphan_files"
            exit 1
        fi
        case "$2" in
            "expire_snapshots")
                echo "Expiring old snapshots for $3..."
                $TRINO_CLI --server $TRINO_SERVER --execute "CALL glue.system.expire_snapshots('$3', INTERVAL '7' DAY);"
                ;;
            "rewrite_data_files")
                echo "Rewriting data files for $3..."
                $TRINO_CLI --server $TRINO_SERVER --execute "CALL glue.system.rewrite_data_files('$3');"
                ;;
            "remove_orphan_files")
                echo "Removing orphan files for $3..."
                $TRINO_CLI --server $TRINO_SERVER --execute "CALL glue.system.remove_orphan_files('$3');"
                ;;
            *)
                echo "Unknown maintenance operation: $2"
                exit 1
                ;;
        esac
        ;;
    *)
        echo "Trino Data Migration Helper"
        echo "Usage: trino-migrate <command> [options]"
        echo ""
        echo "Commands:"
        echo "  list-catalogs                     - List all available catalogs"
        echo "  list-tables <catalog.schema>      - List tables in a schema"
        echo "  describe-table <catalog.schema.table> - Describe table schema"
        echo "  migrate-table <source> <target>   - Migrate data between catalogs"
        echo "  maintenance <operation> <table>   - Run Iceberg maintenance operations"
        echo ""
        echo "Examples:"
        echo "  trino-migrate list-catalogs"
        echo "  trino-migrate list-tables glue.default"
        echo "  trino-migrate migrate-table snowflake.public.users glue.default.users"
        echo "  trino-migrate maintenance expire_snapshots default.users"
        exit 0
        ;;
esac
EOF

sudo chmod +x /usr/local/bin/trino-migrate

# Create validation script for Trino setup
sudo tee /usr/local/bin/validate-trino-setup > /dev/null <<'EOF'
#!/bin/bash
echo "Validating Trino catalog setup..."

TRINO_CLI="/usr/lib/trino/bin/trino"
SERVER="localhost:8443"

# Wait for Trino to be ready
echo "Waiting for Trino to start..."
for i in {1..30}; do
    if curl -s http://localhost:8443/v1/info >/dev/null 2>&1; then
        echo "[OK] Trino server is running"
        break
    fi
    if [ $i -eq 30 ]; then
        echo "[ERROR] Trino server failed to start within 5 minutes"
        exit 1
    fi
    sleep 10
done

# Test catalog connectivity
%{ if glue_catalog_enabled ~}
echo "Testing AWS Glue catalog connectivity..."
$TRINO_CLI --server $SERVER --execute "SHOW SCHEMAS FROM glue;" >/dev/null 2>&1
if [ $? -eq 0 ]; then
    echo "[OK] AWS Glue catalog connectivity verified"
else
    echo "[ERROR] Failed to connect to AWS Glue catalog"
fi
%{ endif ~}

%{ if snowflake_config != null && snowflake_config.account != "" ~}
echo "Testing Snowflake catalog connectivity..."
# Note: This requires Snowflake credentials to be set
if [ ! -z "$SNOWFLAKE_USER" ] && [ ! -z "$SNOWFLAKE_PASSWORD" ]; then
    $TRINO_CLI --server $SERVER --execute "SHOW SCHEMAS FROM snowflake;" >/dev/null 2>&1
    if [ $? -eq 0 ]; then
        echo "[OK] Snowflake catalog connectivity verified"
    else
        echo "[ERROR] Failed to connect to Snowflake catalog (check credentials)"
    fi
else
    echo "[WARNING] Snowflake credentials not set - skipping connectivity test"
fi
%{ endif ~}

echo "Trino catalog setup validation completed"
echo "Use 'trino-migrate' command for data migration tasks"
EOF

sudo chmod +x /usr/local/bin/validate-trino-setup

# Restart Trino service
sudo systemctl restart trino-server || sudo service trino-server restart || echo "Trino server not running, will start on first use"

echo "$(date): Trino catalog configuration completed"
echo "$(date): Available catalogs: glue (primary)${hive_catalog_enabled ? ", hive" : ""}${polaris_catalog_enabled ? ", polaris" : ""}${snowflake_config != null ? ", snowflake" : ""}, memory, system"
echo "$(date): Use 'trino-migrate' for common data migration tasks"
echo "$(date): Use 'validate-trino-setup' to verify the configuration"