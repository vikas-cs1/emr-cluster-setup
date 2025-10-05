#!/bin/bash

# EMR Cluster Backup Script
# Creates backups of configuration and metadata

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly BACKUP_DIR="/tmp/emr-backup-$(date +%Y%m%d-%H%M%S)"

ENVIRONMENT=""
S3_BACKUP_BUCKET=""

usage() {
    cat << EOF
Usage: $0 -e ENVIRONMENT -b S3_BUCKET

Backup EMR cluster configuration and metadata

Required Arguments:
    -e, --environment ENVIRONMENT    Target environment (dev, staging, prod)
    -b, --backup-bucket BUCKET      S3 bucket for backups

Options:
    -h, --help                      Show this help message

Examples:
    $0 -e prod -b my-backup-bucket
EOF
}

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

error_exit() {
    log "ERROR: $1"
    exit 1
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -e|--environment)
            ENVIRONMENT="$2"
            shift 2
            ;;
        -b|--backup-bucket)
            S3_BACKUP_BUCKET="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown parameter: $1"
            usage
            exit 1
            ;;
    esac
done

# Validate required arguments
if [[ -z "$ENVIRONMENT" ]]; then
    error_exit "Environment must be specified with -e/--environment"
fi

if [[ -z "$S3_BACKUP_BUCKET" ]]; then
    error_exit "Backup bucket must be specified with -b/--backup-bucket"
fi

if [[ ! "$ENVIRONMENT" =~ ^(dev|staging|prod)$ ]]; then
    error_exit "Environment must be one of: dev, staging, prod"
fi

# Check for required tools
command -v aws >/dev/null 2>&1 || error_exit "AWS CLI is not installed or not in PATH"
command -v jq >/dev/null 2>&1 || error_exit "jq is not installed or not in PATH"

# Check AWS credentials
aws sts get-caller-identity >/dev/null 2>&1 || error_exit "AWS credentials not configured or invalid"

log "Starting backup for environment: $ENVIRONMENT"

# Create backup directory
mkdir -p "$BACKUP_DIR"
cd "$BACKUP_DIR"

# Get cluster information
CLUSTER_ID=$(aws emr list-clusters --active --query "Clusters[?Tags[?Key=='Environment' && Value=='$ENVIRONMENT']].Id" --output text)

if [[ -z "$CLUSTER_ID" || "$CLUSTER_ID" == "None" ]]; then
    error_exit "No active EMR cluster found for environment: $ENVIRONMENT"
fi

log "Found cluster ID: $CLUSTER_ID"

# Backup cluster configuration
log "Backing up cluster configuration..."
aws emr describe-cluster --cluster-id "$CLUSTER_ID" > cluster-config.json

# Backup instance groups
log "Backing up instance groups..."
aws emr list-instance-groups --cluster-id "$CLUSTER_ID" > instance-groups.json

# Backup steps
log "Backing up cluster steps..."
aws emr list-steps --cluster-id "$CLUSTER_ID" > steps.json

# Backup security configuration if exists
SECURITY_CONFIG=$(jq -r '.Cluster.SecurityConfiguration // empty' cluster-config.json)
if [[ -n "$SECURITY_CONFIG" ]]; then
    log "Backing up security configuration: $SECURITY_CONFIG"
    aws emr describe-security-configuration --name "$SECURITY_CONFIG" > security-config.json || log "Warning: Could not backup security configuration"
fi

# Backup bootstrap actions
log "Backing up bootstrap actions..."
jq '.Cluster.BootstrapActions' cluster-config.json > bootstrap-actions.json

# Get cluster metadata
CLUSTER_NAME=$(jq -r '.Cluster.Name' cluster-config.json)
MASTER_DNS=$(jq -r '.Cluster.MasterPublicDnsName // "N/A"' cluster-config.json)

# Create backup manifest
log "Creating backup manifest..."
cat > backup-manifest.json << EOF
{
    "backup_timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
    "environment": "$ENVIRONMENT",
    "cluster_id": "$CLUSTER_ID",
    "cluster_name": "$CLUSTER_NAME",
    "master_dns": "$MASTER_DNS",
    "backup_location": "s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/$(date +%Y%m%d-%H%M%S)/",
    "files": [
        "cluster-config.json",
        "instance-groups.json",
        "steps.json",
        "bootstrap-actions.json"
    ]
}
EOF

# Add security config to manifest if it exists
if [[ -f "security-config.json" ]]; then
    jq '.files += ["security-config.json"]' backup-manifest.json > temp.json && mv temp.json backup-manifest.json
fi

# If we can access the cluster, backup additional configurations
if [[ "$MASTER_DNS" != "N/A" && "$MASTER_DNS" != "null" ]]; then
    log "Attempting to backup runtime configurations from master node..."

    # Try to backup Trino configuration (requires SSH key)
    # Note: This would require SSH access which we can't do in this script
    # Users would need to run this manually or set up SSH keys

    echo "# To backup runtime configurations, SSH to the master node and run:" > runtime-backup-commands.txt
    echo "ssh -i your-key.pem hadoop@$MASTER_DNS << 'EOF'" >> runtime-backup-commands.txt
    echo "sudo tar -czf /tmp/trino-config.tar.gz /etc/trino/ 2>/dev/null || true" >> runtime-backup-commands.txt
    echo "sudo tar -czf /tmp/spark-config.tar.gz /etc/spark/conf/ 2>/dev/null || true" >> runtime-backup-commands.txt
    echo "sudo tar -czf /tmp/hive-config.tar.gz /etc/hive/conf/ 2>/dev/null || true" >> runtime-backup-commands.txt
    echo "aws s3 cp /tmp/trino-config.tar.gz s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/$(date +%Y%m%d-%H%M%S)/runtime/" >> runtime-backup-commands.txt
    echo "aws s3 cp /tmp/spark-config.tar.gz s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/$(date +%Y%m%d-%H%M%S)/runtime/" >> runtime-backup-commands.txt
    echo "aws s3 cp /tmp/hive-config.tar.gz s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/$(date +%Y%m%d-%H%M%S)/runtime/" >> runtime-backup-commands.txt
    echo "EOF" >> runtime-backup-commands.txt

    jq '.files += ["runtime-backup-commands.txt"]' backup-manifest.json > temp.json && mv temp.json backup-manifest.json
fi

# Upload backup to S3
BACKUP_PREFIX="emr-backups/$ENVIRONMENT/$(date +%Y%m%d-%H%M%S)"
log "Uploading backup to S3: s3://$S3_BACKUP_BUCKET/$BACKUP_PREFIX/"

aws s3 sync . "s3://$S3_BACKUP_BUCKET/$BACKUP_PREFIX/" || error_exit "Failed to upload backup to S3"

# Update the manifest with the final S3 location
jq --arg location "s3://$S3_BACKUP_BUCKET/$BACKUP_PREFIX/" '.backup_location = $location' backup-manifest.json > temp.json && mv temp.json backup-manifest.json
aws s3 cp backup-manifest.json "s3://$S3_BACKUP_BUCKET/$BACKUP_PREFIX/backup-manifest.json"

# Create a latest backup pointer
aws s3 cp backup-manifest.json "s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/latest-backup-manifest.json"

log "Backup completed successfully!"
log "Backup location: s3://$S3_BACKUP_BUCKET/$BACKUP_PREFIX/"

# Display backup information
log "=== Backup Summary ==="
log "Environment: $ENVIRONMENT"
log "Cluster ID: $CLUSTER_ID"
log "Cluster Name: $CLUSTER_NAME"
log "Backup Size: $(du -sh . | cut -f1)"
log "Files backed up:"
jq -r '.files[]' backup-manifest.json | sed 's/^/  - /'

# Cleanup local backup directory
cd /
rm -rf "$BACKUP_DIR"

log "Local backup directory cleaned up"
log "Backup process completed successfully!"

# List recent backups
log "=== Recent Backups ==="
aws s3 ls "s3://$S3_BACKUP_BUCKET/emr-backups/$ENVIRONMENT/" | tail -5