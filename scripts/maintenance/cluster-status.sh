#!/bin/bash

# EMR Cluster Status and Health Check Script
# Provides comprehensive status information about the EMR cluster

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ENVIRONMENT=""
DETAILED=false
JSON_OUTPUT=false

usage() {
    cat << EOF
Usage: $0 -e ENVIRONMENT [OPTIONS]

Check EMR cluster status and health

Required Arguments:
    -e, --environment ENVIRONMENT    Target environment (dev, staging, prod)

Options:
    -d, --detailed                  Show detailed information
    -j, --json                      Output in JSON format
    -h, --help                      Show this help message

Examples:
    $0 -e prod                      Basic status check
    $0 -e prod -d                   Detailed status information
    $0 -e prod -j                   JSON output for automation
EOF
}

log() {
    if [[ "$JSON_OUTPUT" != true ]]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    fi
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
        -d|--detailed)
            DETAILED=true
            shift
            ;;
        -j|--json)
            JSON_OUTPUT=true
            shift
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

if [[ ! "$ENVIRONMENT" =~ ^(dev|staging|prod)$ ]]; then
    error_exit "Environment must be one of: dev, staging, prod"
fi

# Check for required tools
command -v aws >/dev/null 2>&1 || error_exit "AWS CLI is not installed or not in PATH"
command -v jq >/dev/null 2>&1 || error_exit "jq is not installed or not in PATH"

# Check AWS credentials
aws sts get-caller-identity >/dev/null 2>&1 || error_exit "AWS credentials not configured or invalid"

# Get cluster information
log "Retrieving EMR cluster information for environment: $ENVIRONMENT"

# Find cluster by tags
CLUSTER_ID=$(aws emr list-clusters --active --query "Clusters[?Tags[?Key=='Environment' && Value=='$ENVIRONMENT']].Id" --output text)

if [[ -z "$CLUSTER_ID" || "$CLUSTER_ID" == "None" ]]; then
    if [[ "$JSON_OUTPUT" == true ]]; then
        echo '{"status": "not_found", "message": "No active EMR cluster found for environment '$ENVIRONMENT'"}'
    else
        log "No active EMR cluster found for environment: $ENVIRONMENT"
    fi
    exit 1
fi

log "Found cluster ID: $CLUSTER_ID"

# Get cluster details
CLUSTER_INFO=$(aws emr describe-cluster --cluster-id "$CLUSTER_ID" --output json)
CLUSTER_STATUS=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.Status.State')
CLUSTER_NAME=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.Name')
MASTER_DNS=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.MasterPublicDnsName // "N/A"')
CREATION_TIME=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.Status.Timeline.CreationDateTime')

# Get instance groups
INSTANCE_GROUPS=$(aws emr list-instance-groups --cluster-id "$CLUSTER_ID" --output json)

if [[ "$JSON_OUTPUT" == true ]]; then
    # JSON output for automation
    cat << EOF
{
    "cluster_id": "$CLUSTER_ID",
    "cluster_name": "$CLUSTER_NAME",
    "environment": "$ENVIRONMENT",
    "status": "$CLUSTER_STATUS",
    "master_dns": "$MASTER_DNS",
    "creation_time": "$CREATION_TIME",
    "instance_groups": $(echo "$INSTANCE_GROUPS" | jq '.InstanceGroups'),
    "cluster_info": $(echo "$CLUSTER_INFO" | jq '.Cluster'),
    "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
else
    # Human-readable output
    echo
    log "=== EMR Cluster Status ==="
    log "Environment: $ENVIRONMENT"
    log "Cluster ID: $CLUSTER_ID"
    log "Cluster Name: $CLUSTER_NAME"
    log "Status: $CLUSTER_STATUS"
    log "Master DNS: $MASTER_DNS"
    log "Created: $CREATION_TIME"
    echo

    # Instance group summary
    log "=== Instance Groups ==="
    echo "$INSTANCE_GROUPS" | jq -r '.InstanceGroups[] | "\(.InstanceGroupType): \(.RequestedInstanceCount) x \(.InstanceType) (\(.Status.State))"'
    echo

    # Service URLs
    if [[ "$MASTER_DNS" != "N/A" && "$MASTER_DNS" != "null" ]]; then
        log "=== Service URLs ==="
        log "Trino UI: https://$MASTER_DNS:8443"
        log "Spark History Server: https://$MASTER_DNS:18080"
        log "Jupyter: https://$MASTER_DNS:9443"
        log "YARN ResourceManager: http://$MASTER_DNS:8088"
        log "HDFS NameNode: http://$MASTER_DNS:9870"
        echo
        log "SSH Access: ssh -i ~/.ssh/your-key.pem hadoop@$MASTER_DNS"
        echo
    fi

    if [[ "$DETAILED" == true ]]; then
        # Detailed information
        log "=== Detailed Cluster Information ==="

        # Applications
        log "Applications:"
        echo "$CLUSTER_INFO" | jq -r '.Cluster.Applications[].Name' | sort | sed 's/^/  - /'
        echo

        # Security configuration
        SECURITY_CONFIG=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.SecurityConfiguration // "None"')
        log "Security Configuration: $SECURITY_CONFIG"

        # Log URI
        LOG_URI=$(echo "$CLUSTER_INFO" | jq -r '.Cluster.LogUri // "None"')
        log "Log URI: $LOG_URI"

        # Auto-scaling
        log "Auto-scaling Status:"
        echo "$INSTANCE_GROUPS" | jq -r '.InstanceGroups[] | select(.InstanceGroupType == "TASK") | "  Task Group: \(.AutoScalingPolicy.Status.State // "Disabled")"'

        echo

        # Get cluster metrics from CloudWatch
        log "=== CloudWatch Metrics (Last 1 Hour) ==="

        # Memory utilization
        MEMORY_METRICS=$(aws cloudwatch get-metric-statistics \
            --namespace AWS/ElasticMapReduce \
            --metric-name YARNMemoryAvailablePercentage \
            --dimensions Name=JobFlowId,Value="$CLUSTER_ID" \
            --start-time "$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S)" \
            --end-time "$(date -u +%Y-%m-%dT%H:%M:%S)" \
            --period 3600 \
            --statistics Average \
            --output json 2>/dev/null || echo '{"Datapoints":[]}')

        if [[ $(echo "$MEMORY_METRICS" | jq '.Datapoints | length') -gt 0 ]]; then
            MEMORY_AVG=$(echo "$MEMORY_METRICS" | jq -r '.Datapoints[0].Average // "N/A"')
            log "Average Memory Available: ${MEMORY_AVG}%"
        else
            log "Memory metrics: No data available"
        fi

        # Running applications
        log "=== Running Applications ==="
        if command -v curl >/dev/null 2>&1 && [[ "$MASTER_DNS" != "N/A" && "$MASTER_DNS" != "null" ]]; then
            YARN_APPS=$(curl -s "http://$MASTER_DNS:8088/ws/v1/cluster/apps?states=running" 2>/dev/null || echo '{"apps":null}')
            RUNNING_COUNT=$(echo "$YARN_APPS" | jq '.apps.app | length // 0')
            log "Running YARN Applications: $RUNNING_COUNT"

            if [[ "$RUNNING_COUNT" -gt 0 ]]; then
                echo "$YARN_APPS" | jq -r '.apps.app[] | "  - \(.name) (\(.applicationType)) - \(.state)"' || true
            fi
        else
            log "Cannot retrieve running applications (curl not available or master DNS not accessible)"
        fi

        echo

        # Check service health
        log "=== Service Health Checks ==="
        if [[ "$MASTER_DNS" != "N/A" && "$MASTER_DNS" != "null" ]]; then
            # Trino health
            if curl -k -s "https://$MASTER_DNS:8443/v1/info" >/dev/null 2>&1; then
                log "Trino: [OK] Healthy"
            else
                log "Trino: [ERROR] Unhealthy or not responding"
            fi

            # Spark History Server health
            if curl -s "http://$MASTER_DNS:18080" >/dev/null 2>&1; then
                log "Spark History Server: [OK] Healthy"
            else
                log "Spark History Server: [ERROR] Unhealthy or not responding"
            fi

            # YARN ResourceManager health
            if curl -s "http://$MASTER_DNS:8088/ws/v1/cluster/info" >/dev/null 2>&1; then
                log "YARN ResourceManager: [OK] Healthy"
            else
                log "YARN ResourceManager: [ERROR] Unhealthy or not responding"
            fi
        else
            log "Cannot perform health checks: Master DNS not available"
        fi
    fi

    # Status summary
    echo
    case "$CLUSTER_STATUS" in
        "RUNNING")
            log "[OK] Cluster is running and healthy"
            exit 0
            ;;
        "WAITING")
            log "[WARNING] Cluster is waiting for work"
            exit 0
            ;;
        "STARTING")
            log "⏳ Cluster is starting up"
            exit 0
            ;;
        "TERMINATING")
            log "[WARNING] Cluster is terminating"
            exit 1
            ;;
        "TERMINATED")
            log "[ERROR] Cluster is terminated"
            exit 1
            ;;
        "TERMINATED_WITH_ERRORS")
            log "[ERROR] Cluster terminated with errors"
            exit 1
            ;;
        *)
            log "? Unknown cluster status: $CLUSTER_STATUS"
            exit 1
            ;;
    esac
fi