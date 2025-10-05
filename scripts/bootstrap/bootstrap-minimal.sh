#!/bin/bash

# Minimal EMR Bootstrap Script - Fixed Version
# Focuses on essential configuration without problematic dependencies

set -e

# Configuration variables
readonly LOG_FILE="/var/log/bootstrap-minimal-$(date +%Y%m%d-%H%M%S).log"

# Parse command line arguments
S3_BUCKET=""
SNOWFLAKE_ACCOUNT=""
SNOWFLAKE_DATABASE=""
SNOWFLAKE_WAREHOUSE=""
SNOWFLAKE_SCHEMA=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --s3-bucket)
            S3_BUCKET="$2"
            shift 2
            ;;
        --snowflake-account)
            SNOWFLAKE_ACCOUNT="$2"
            shift 2
            ;;
        --snowflake-database)
            SNOWFLAKE_DATABASE="$2"
            shift 2
            ;;
        --snowflake-warehouse)
            SNOWFLAKE_WAREHOUSE="$2"
            shift 2
            ;;
        --snowflake-schema)
            SNOWFLAKE_SCHEMA="$2"
            shift 2
            ;;
        *)
            echo "Unknown parameter: $1"
            exit 1
            ;;
    esac
done

# Logging function
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

# Check if running on master node
is_master() {
    grep -q '"isMaster":true' /mnt/var/lib/info/instance.json 2>/dev/null
}

log "Starting minimal EMR bootstrap script..."

# Install only essential packages
log "Installing essential packages..."
sudo yum update -y
sudo yum install -y htop iotop git wget curl unzip jq python3-pip

# Install essential Python packages
log "Installing Python packages..."
sudo pip3 install boto3 pyarrow pyspark trino snowflake-connector-python || log "Warning: Some Python packages failed to install"

# Download and install Iceberg JARs (essential for Iceberg support)
log "Installing Iceberg JARs..."
ICEBERG_VERSION="1.4.2"
ICEBERG_JAR="iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar"

sudo mkdir -p /usr/lib/iceberg/lib
cd /tmp

# Download Iceberg JAR
wget -q "https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-spark-runtime-3.5_2.12/${ICEBERG_VERSION}/${ICEBERG_JAR}" || {
    log "ERROR: Failed to download Iceberg JAR"
    exit 1
}

sudo cp "$ICEBERG_JAR" /usr/lib/iceberg/lib/
sudo cp "$ICEBERG_JAR" /usr/lib/spark/jars/

# Basic Spark configuration for Iceberg
log "Configuring Spark for Iceberg..."
sudo tee -a /etc/spark/conf/spark-defaults.conf > /dev/null <<EOF

# Iceberg configuration
spark.sql.extensions=org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions
spark.sql.catalog.spark_catalog=org.apache.iceberg.spark.SparkSessionCatalog
spark.sql.catalog.spark_catalog.type=hive
spark.sql.catalog.glue_catalog=org.apache.iceberg.spark.SparkCatalog
spark.sql.catalog.glue_catalog.catalog-impl=org.apache.iceberg.aws.glue.GlueCatalog
spark.sql.catalog.glue_catalog.io-impl=org.apache.iceberg.aws.s3.S3FileIO
EOF

if [[ -n "$S3_BUCKET" ]]; then
    sudo tee -a /etc/spark/conf/spark-defaults.conf > /dev/null <<EOF
spark.sql.catalog.glue_catalog.warehouse=s3://${S3_BUCKET}/warehouse/
EOF
fi

# Basic system tuning
log "Applying basic system tuning..."
sudo tee -a /etc/sysctl.conf > /dev/null <<EOF
# Basic network tuning
net.core.rmem_max = 134217728
net.core.wmem_max = 134217728
fs.file-max = 1048576
EOF

sudo sysctl -p || log "Warning: Failed to apply sysctl settings"

# Set reasonable ulimits
sudo tee -a /etc/security/limits.conf > /dev/null <<EOF
* soft nofile 32768
* hard nofile 65536
* soft nproc 16384
* hard nproc 32768
EOF

# Clean up
log "Cleaning up..."
rm -f /tmp/*.jar

log "Minimal bootstrap script completed successfully!"

# Simple validation
if [[ -f "/usr/lib/spark/jars/$ICEBERG_JAR" ]]; then
    log "SUCCESS: Iceberg JAR installed successfully"
else
    log "ERROR: Iceberg JAR installation failed"
    exit 1
fi

log "Bootstrap script execution finished at $(date)"