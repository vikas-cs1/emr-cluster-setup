#!/bin/bash

# Incremental Deployment Script for Ambari EMR Infrastructure
# Usage: ./deploy-incremental.sh <environment> [feature1,feature2,...]

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TERRAFORM_DIR="$PROJECT_ROOT/terraform"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored output
print_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to show usage
usage() {
    echo "Data Migration and Iceberg Maintenance EMR Deployment"
    echo "Usage: $0 <environment> [features]"
    echo ""
    echo "Environment: dev, staging, prod"
    echo ""
    echo "Base Features (always enabled):"
    echo "  - AWS Glue catalog (primary)"
    echo "  - Apache Iceberg support"
    echo "  - Snowflake data migration"
    echo "  - Spark 3.5 with optimizations"
    echo "  - Trino multi-catalog support"
    echo ""
    echo "Progressive Features (optional, comma-separated):"
    echo "  hive_catalog     - Add external Hive Metastore catalog"
    echo "  polaris_catalog  - Add Polaris catalog support"
    echo "  ldap_auth        - Add LDAP authentication"
    echo "  ranger_auth      - Add Apache Ranger authorization"
    echo ""
    echo "Examples:"
    echo "  $0 dev                                    # Deploy with base features only"
    echo "  $0 dev hive_catalog                       # Add external Hive Metastore"
    echo "  $0 dev hive_catalog,polaris_catalog       # Add both Hive and Polaris"
    echo "  $0 prod hive_catalog,ldap_auth,ranger_auth # Production with full security"
    exit 1
}

# Validate arguments
if [ $# -lt 1 ]; then
    usage
fi

ENVIRONMENT=$1
FEATURES=${2:-""}

# Validate environment
if [[ ! "$ENVIRONMENT" =~ ^(dev|staging|prod)$ ]]; then
    print_error "Invalid environment: $ENVIRONMENT"
    usage
fi

print_info "Starting incremental deployment for environment: $ENVIRONMENT"

# Change to terraform directory
cd "$TERRAFORM_DIR"

# Check if environment directory exists
ENV_DIR="environments/$ENVIRONMENT"
if [ ! -d "$ENV_DIR" ]; then
    print_error "Environment directory not found: $ENV_DIR"
    exit 1
fi

# Create temporary tfvars file with feature overrides
TEMP_TFVARS=$(mktemp)
cp "$ENV_DIR/terraform.tfvars" "$TEMP_TFVARS"

# Override features if specified
if [ -n "$FEATURES" ]; then
    print_info "Overriding features: $FEATURES"

    # Start with base features enabled, progressive features disabled
    {
        echo ""
        echo "# Feature overrides from command line"
        echo "feature_flags = {"
        echo "  # Base features (always enabled)"
        echo "  glue_catalog         = true"
        echo "  iceberg_support      = true"
        echo "  snowflake_migration  = true"
        echo ""
        echo "  # Progressive features (controlled by command line)"
        echo "  hive_catalog         = false"
        echo "  polaris_catalog      = false"
        echo "  ldap_auth            = false"
        echo "  ranger_auth          = false"
    } >> "$TEMP_TFVARS"

    # Enable specified features
    IFS=',' read -ra FEATURE_ARRAY <<< "$FEATURES"
    for feature in "${FEATURE_ARRAY[@]}"; do
        feature=$(echo "$feature" | xargs)  # trim whitespace
        if [[ "$feature" =~ ^(hive_catalog|polaris_catalog|ldap_auth|ranger_auth)$ ]]; then
            print_info "Enabling progressive feature: $feature"
            # Replace the false with true for this feature
            sed -i "s/${feature}.*= false/${feature}        = true/" "$TEMP_TFVARS"
        else
            print_warning "Unknown feature: $feature (valid: hive_catalog, polaris_catalog, ldap_auth, ranger_auth)"
        fi
    done

    echo "}" >> "$TEMP_TFVARS"
fi

# Initialize Terraform if needed
if [ ! -d ".terraform" ]; then
    print_info "Initializing Terraform..."
    terraform init
fi

# Validate configuration
print_info "Validating Terraform configuration..."
terraform validate

# Plan deployment
print_info "Planning deployment..."
terraform plan \
    -var-file="$TEMP_TFVARS" \
    -out="$ENVIRONMENT.tfplan"

# Show plan summary
print_info "Deployment plan created. Review the plan above."
echo ""
read -p "Do you want to apply this plan? (y/N): " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    print_info "Applying deployment..."
    terraform apply "$ENVIRONMENT.tfplan"

    print_info "Deployment completed successfully!"

    # Show important outputs
    echo ""
    print_info "Data Migration EMR Cluster Information:"
    terraform output -json | jq -r '
        if .emr_cluster_id then
            "EMR Cluster ID: " + .emr_cluster_id.value
        else empty end,
        if .emr_master_public_dns then
            "EMR Master DNS: " + .emr_master_public_dns.value
        else empty end,
        if .trino_endpoint then
            "Trino Endpoint: " + .trino_endpoint.value
        else empty end,
        if .spark_history_server then
            "Spark History Server: " + .spark_history_server.value
        else empty end,
        if .iceberg_warehouse_location then
            "Iceberg Warehouse: " + .iceberg_warehouse_location.value
        else empty end'

    echo ""
    print_info "Useful commands to run on the EMR cluster:"
    terraform output -json | jq -r '.useful_commands.value | to_entries[] | "  " + .key + ": " + .value'

else
    print_info "Deployment cancelled by user"
    rm -f "$ENVIRONMENT.tfplan"
fi

# Cleanup
rm -f "$TEMP_TFVARS"

print_info "Script completed."