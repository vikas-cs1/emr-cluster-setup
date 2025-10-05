#!/bin/bash

# EMR Bootstrap Script for Trino and Spark with Iceberg
# This script sets up the production-grade configuration for Trino and Spark

set -euo pipefail

# Configuration variables
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LOG_FILE="/var/log/bootstrap-$(date +%Y%m%d-%H%M%S).log"
readonly S3_BUCKET=""
readonly SNOWFLAKE_ACCOUNT=""
readonly SNOWFLAKE_DATABASE=""
readonly SNOWFLAKE_WAREHOUSE=""
readonly SNOWFLAKE_SCHEMA=""

# Parse command line arguments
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

# Error handling
error_exit() {
    log "ERROR: $1"
    exit 1
}

# Check if running on master node
is_master() {
    grep -q '"isMaster":true' /mnt/var/lib/info/instance.json 2>/dev/null
}

log "Starting EMR bootstrap script..."

# Update system packages
log "Updating system packages..."
sudo yum update -y || error_exit "Failed to update packages"

# Install additional packages
log "Installing additional packages..."
sudo yum install -y \
    htop \
    iotop \
    git \
    wget \
    curl \
    unzip \
    jq \
    python3-pip \
    openssl \
    mariadb \
    || error_exit "Failed to install packages"

# Install Python packages
log "Installing Python packages..."
sudo pip3 install \
    boto3 \
    pandas \
    numpy \
    pyarrow \
    pyspark \
    trino \
    snowflake-connector-python \
    || error_exit "Failed to install Python packages"

# Download configurations from S3
log "Downloading configurations from S3..."
if [[ -n "$S3_BUCKET" ]]; then
    aws s3 sync "s3://$S3_BUCKET/configs/" /tmp/configs/ --region us-east-1 || log "Warning: Failed to download configs from S3"
fi

# Configure Trino
if is_master; then
    log "Configuring Trino on master node..."

    # Create Trino directories
    sudo mkdir -p /etc/trino/{catalog,conf}
    sudo mkdir -p /var/lib/trino/data
    sudo mkdir -p /var/log/trino

    # Set permissions
    sudo chown -R trino:trino /etc/trino /var/lib/trino /var/log/trino 2>/dev/null || true

    # Copy Trino configurations
    if [[ -f /tmp/configs/trino/config/config.properties ]]; then
        sudo cp /tmp/configs/trino/config/* /etc/trino/conf/ || log "Warning: Failed to copy Trino config"
        sudo cp /tmp/configs/trino/catalog/* /etc/trino/catalog/ || log "Warning: Failed to copy Trino catalogs"
    fi

    # Generate node ID
    NODE_ID=$(uname -n)-$(date +%s)
    sudo sed -i "s/\${NODE_ID}/$NODE_ID/g" /etc/trino/conf/node.properties 2>/dev/null || true

    # Update catalog configurations with actual values
    if [[ -n "$S3_BUCKET" ]]; then
        sudo find /etc/trino/catalog -name "*.properties" -exec sed -i "s/BUCKET_NAME/$S3_BUCKET/g" {} \;
    fi

    if [[ -n "$SNOWFLAKE_ACCOUNT" ]]; then
        sudo sed -i "s/ACCOUNT/$SNOWFLAKE_ACCOUNT/g" /etc/trino/catalog/snowflake.properties 2>/dev/null || true
        sudo sed -i "s/DATABASE/$SNOWFLAKE_DATABASE/g" /etc/trino/catalog/snowflake.properties 2>/dev/null || true
        sudo sed -i "s/WAREHOUSE/$SNOWFLAKE_WAREHOUSE/g" /etc/trino/catalog/snowflake.properties 2>/dev/null || true
        sudo sed -i "s/SCHEMA/$SNOWFLAKE_SCHEMA/g" /etc/trino/catalog/snowflake.properties 2>/dev/null || true
    fi

    # Create SSL keystore for Trino
    log "Creating SSL keystore for Trino..."
    sudo keytool -genkeypair -alias trino -keyalg RSA -keysize 2048 \
        -dname "CN=$(hostname),OU=DataEngineering,O=Company,C=US" \
        -keystore /etc/trino/keystore.jks -storepass changeit -keypass changeit \
        -validity 3650 2>/dev/null || log "Warning: Failed to create keystore"

    # Set up Trino authentication
    if [[ -f /tmp/configs/auth/password-authenticator.properties ]]; then
        sudo cp /tmp/configs/auth/* /etc/trino/ || log "Warning: Failed to copy auth configs"
    fi
fi

# Configure Spark
log "Configuring Spark..."
if [[ -f /tmp/configs/spark/spark-defaults.conf ]]; then
    sudo cp /tmp/configs/spark/spark-defaults.conf /etc/spark/conf/ || log "Warning: Failed to copy Spark config"
    sudo cp /tmp/configs/spark/spark-env.sh /etc/spark/conf/ || log "Warning: Failed to copy Spark env"
fi

# Update Spark configurations with actual values
if [[ -n "$S3_BUCKET" ]]; then
    sudo sed -i "s/BUCKET_NAME/$S3_BUCKET/g" /etc/spark/conf/spark-defaults.conf 2>/dev/null || true
fi

# Download and install Iceberg JARs
log "Installing Iceberg JARs..."
ICEBERG_VERSION="1.4.2"
SPARK_VERSION="3.5"
ICEBERG_JAR="iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar"

sudo mkdir -p /usr/lib/iceberg/lib
cd /tmp

# Download Iceberg JAR
wget -q "https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-spark-runtime-3.5_2.12/${ICEBERG_VERSION}/${ICEBERG_JAR}" \
    || error_exit "Failed to download Iceberg JAR"

sudo cp "$ICEBERG_JAR" /usr/lib/iceberg/lib/
sudo cp "$ICEBERG_JAR" /usr/lib/spark/jars/

# Download additional JARs for connectors
log "Downloading additional connector JARs..."

# Snowflake JDBC driver
SNOWFLAKE_JDBC_VERSION="3.14.3"
SNOWFLAKE_JDBC="snowflake-jdbc-${SNOWFLAKE_JDBC_VERSION}.jar"
wget -q "https://repo1.maven.org/maven2/net/snowflake/snowflake-jdbc/${SNOWFLAKE_JDBC_VERSION}/${SNOWFLAKE_JDBC}" \
    || log "Warning: Failed to download Snowflake JDBC driver"
sudo cp "$SNOWFLAKE_JDBC" /usr/lib/trino/plugin/snowflake/ 2>/dev/null || true

# AWS SDK JARs for Iceberg
AWS_SDK_VERSION="2.21.29"
for jar in "s3" "glue" "sts" "dynamodb"; do
    AWS_JAR="$jar-${AWS_SDK_VERSION}.jar"
    wget -q "https://repo1.maven.org/maven2/software/amazon/awssdk/$jar/${AWS_SDK_VERSION}/${AWS_JAR}" \
        || log "Warning: Failed to download AWS $jar JAR"
    sudo cp "$AWS_JAR" /usr/lib/iceberg/lib/ 2>/dev/null || true
    sudo cp "$AWS_JAR" /usr/lib/spark/jars/ 2>/dev/null || true
done

# Configure Hive Metastore
log "Configuring Hive Metastore..."
if is_master; then
    # Install and configure MariaDB for Hive Metastore
    sudo systemctl start mariadb
    sudo systemctl enable mariadb

    # Initialize Hive schema
    mysql -u root -e "CREATE DATABASE IF NOT EXISTS hive;" 2>/dev/null || true
    mysql -u root -e "CREATE USER IF NOT EXISTS 'hive'@'localhost' IDENTIFIED BY 'hive';" 2>/dev/null || true
    mysql -u root -e "GRANT ALL PRIVILEGES ON hive.* TO 'hive'@'localhost';" 2>/dev/null || true
    mysql -u root -e "FLUSH PRIVILEGES;" 2>/dev/null || true

    # Initialize Hive Metastore schema
    cd /usr/lib/hive/bin
    sudo -u hive ./schematool -dbType mysql -initSchema || log "Warning: Failed to initialize Hive schema"
fi

# Set up monitoring
log "Setting up monitoring..."
sudo mkdir -p /var/log/trino /var/log/spark /var/log/hive

# Configure log rotation
sudo tee /etc/logrotate.d/trino > /dev/null <<EOF
/var/log/trino/*.log {
    daily
    missingok
    rotate 7
    compress
    notifempty
    create 0644 trino trino
    copytruncate
}
EOF

sudo tee /etc/logrotate.d/spark-custom > /dev/null <<EOF
/var/log/spark/*.log {
    daily
    missingok
    rotate 7
    compress
    notifempty
    create 0644 spark spark
    copytruncate
}
EOF

# Set up CloudWatch agent
log "Setting up CloudWatch agent..."
wget -q https://s3.amazonaws.com/amazoncloudwatch-agent/amazon_linux/amd64/latest/amazon-cloudwatch-agent.rpm
sudo rpm -U ./amazon-cloudwatch-agent.rpm

# Configure CloudWatch agent
sudo tee /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json > /dev/null <<EOF
{
    "agent": {
        "metrics_collection_interval": 60,
        "run_as_user": "cwagent"
    },
    "logs": {
        "logs_collected": {
            "files": {
                "collect_list": [
                    {
                        "file_path": "/var/log/trino/server.log",
                        "log_group_name": "/aws/emr/trino",
                        "log_stream_name": "{instance_id}/server.log"
                    },
                    {
                        "file_path": "/var/log/spark/spark-history-server.out",
                        "log_group_name": "/aws/emr/spark",
                        "log_stream_name": "{instance_id}/history-server.log"
                    }
                ]
            }
        }
    },
    "metrics": {
        "namespace": "AWS/EMR/Custom",
        "metrics_collected": {
            "cpu": {
                "measurement": [
                    "cpu_usage_idle",
                    "cpu_usage_iowait",
                    "cpu_usage_user",
                    "cpu_usage_system"
                ],
                "metrics_collection_interval": 60
            },
            "disk": {
                "measurement": [
                    "used_percent"
                ],
                "metrics_collection_interval": 60,
                "resources": [
                    "*"
                ]
            },
            "diskio": {
                "measurement": [
                    "io_time"
                ],
                "metrics_collection_interval": 60,
                "resources": [
                    "*"
                ]
            },
            "mem": {
                "measurement": [
                    "mem_used_percent"
                ],
                "metrics_collection_interval": 60
            }
        }
    }
}
EOF

# Start CloudWatch agent
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config -m ec2 \
    -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json -s

# Set up performance tuning
log "Applying performance tuning..."

# Kernel parameters
sudo tee -a /etc/sysctl.conf > /dev/null <<EOF
# Network tuning
net.core.rmem_max = 268435456
net.core.wmem_max = 268435456
net.ipv4.tcp_rmem = 4096 65536 268435456
net.ipv4.tcp_wmem = 4096 65536 268435456
net.core.netdev_max_backlog = 5000

# File system tuning
fs.file-max = 2097152
vm.max_map_count = 262144
vm.swappiness = 10
EOF

sudo sysctl -p

# Increase ulimits
sudo tee -a /etc/security/limits.conf > /dev/null <<EOF
* soft nofile 65536
* hard nofile 65536
* soft nproc 32768
* hard nproc 32768
trino soft nofile 65536
trino hard nofile 65536
spark soft nofile 65536
spark hard nofile 65536
EOF

# Create startup scripts
if is_master; then
    log "Creating startup scripts..."

    sudo tee /usr/local/bin/start-trino.sh > /dev/null <<'EOF'
#!/bin/bash
export JAVA_HOME=/usr/lib/jvm/java-11-amazon-corretto
export PATH=$JAVA_HOME/bin:$PATH
cd /usr/lib/trino
sudo -u trino bin/launcher start
EOF

    sudo chmod +x /usr/local/bin/start-trino.sh

    # Create systemd service for Trino
    sudo tee /etc/systemd/system/trino.service > /dev/null <<EOF
[Unit]
Description=Trino Server
After=network.target

[Service]
Type=forking
User=trino
Group=trino
ExecStart=/usr/local/bin/start-trino.sh
ExecStop=/usr/lib/trino/bin/launcher stop
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF

    sudo systemctl daemon-reload
    sudo systemctl enable trino
fi

# Clean up temporary files
log "Cleaning up..."
rm -rf /tmp/configs /tmp/*.jar /tmp/*.rpm

log "Bootstrap script completed successfully!"

# Final status check
log "Checking service status..."
sudo systemctl status mariadb --no-pager || true

if is_master; then
    sudo systemctl status trino --no-pager || true
fi

log "Bootstrap script execution finished at $(date)"