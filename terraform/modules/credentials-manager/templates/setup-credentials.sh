#!/bin/bash

# Credentials Setup Bootstrap Script
# This script retrieves credentials from AWS Secrets Manager and configures them for EMR applications

set -e

# Use a location writable by hadoop user
LOG_FILE="/tmp/credentials-setup.log"
exec > >(tee -a $LOG_FILE) 2>&1

# Also copy log to standard location with sudo
trap 'sudo cp $LOG_FILE /var/log/credentials-setup.log 2>/dev/null || true' EXIT

echo "$(date): Starting credentials setup..."

# Create secure directories
sudo mkdir -p /etc/emr/credentials
sudo chmod 700 /etc/emr/credentials

# Create credential helper utility
sudo tee /usr/local/bin/get-secret > /dev/null <<'EOF'
#!/bin/bash
# Utility to get secrets from AWS Secrets Manager
SECRET_ARN="$1"
KEY="$2"

if [ -z "$SECRET_ARN" ] || [ -z "$KEY" ]; then
    echo "Usage: get-secret <secret-arn> <key>"
    exit 1
fi

aws secretsmanager get-secret-value \
    --secret-id "$SECRET_ARN" \
    --query 'SecretString' \
    --output text | jq -r ".$KEY"
EOF

sudo chmod +x /usr/local/bin/get-secret

%{ if enable_snowflake ~}
# Setup Snowflake credentials
echo "$(date): Setting up Snowflake credentials..."

SNOWFLAKE_USERNAME=$(get-secret "${snowflake_secret_arn}" "username")
SNOWFLAKE_PASSWORD=$(get-secret "${snowflake_secret_arn}" "password")
SNOWFLAKE_ACCOUNT=$(get-secret "${snowflake_secret_arn}" "account")
SNOWFLAKE_WAREHOUSE=$(get-secret "${snowflake_secret_arn}" "warehouse")
SNOWFLAKE_DATABASE=$(get-secret "${snowflake_secret_arn}" "database")
SNOWFLAKE_SCHEMA=$(get-secret "${snowflake_secret_arn}" "schema")
SNOWFLAKE_ROLE=$(get-secret "${snowflake_secret_arn}" "role")

# Create Snowflake connection properties
sudo tee /etc/emr/credentials/snowflake.properties > /dev/null <<EOF
# Snowflake Connection Properties
snowflake.user=$SNOWFLAKE_USERNAME
snowflake.password=$SNOWFLAKE_PASSWORD
snowflake.account=$SNOWFLAKE_ACCOUNT
snowflake.warehouse=$SNOWFLAKE_WAREHOUSE
snowflake.database=$SNOWFLAKE_DATABASE
snowflake.schema=$SNOWFLAKE_SCHEMA
snowflake.role=$SNOWFLAKE_ROLE
snowflake.url=jdbc:snowflake://$SNOWFLAKE_ACCOUNT.snowflakecomputing.com/
EOF

sudo chmod 600 /etc/emr/credentials/snowflake.properties

# Set environment variables for Spark/Trino
sudo tee -a /etc/environment > /dev/null <<EOF

# Snowflake Credentials
export SNOWFLAKE_USER=$SNOWFLAKE_USERNAME
export SNOWFLAKE_PASSWORD=$SNOWFLAKE_PASSWORD
export SNOWFLAKE_ACCOUNT=$SNOWFLAKE_ACCOUNT
export SNOWFLAKE_WAREHOUSE=$SNOWFLAKE_WAREHOUSE
export SNOWFLAKE_DATABASE=$SNOWFLAKE_DATABASE
export SNOWFLAKE_SCHEMA=$SNOWFLAKE_SCHEMA
export SNOWFLAKE_ROLE=$SNOWFLAKE_ROLE
export SNOWFLAKE_URL=jdbc:snowflake://$SNOWFLAKE_ACCOUNT.snowflakecomputing.com/
EOF

# Update Trino Snowflake catalog with credentials
sudo mkdir -p /etc/trino/catalog
sudo tee /etc/trino/catalog/snowflake.properties > /dev/null <<EOF
# Snowflake Catalog Configuration with Credentials
connector.name=snowflake
connection-url=jdbc:snowflake://$SNOWFLAKE_ACCOUNT.snowflakecomputing.com/
connection-user=$SNOWFLAKE_USERNAME
connection-password=$SNOWFLAKE_PASSWORD

# Default connection properties
snowflake.database=$SNOWFLAKE_DATABASE
snowflake.schema=$SNOWFLAKE_SCHEMA
snowflake.warehouse=$SNOWFLAKE_WAREHOUSE
snowflake.role=$SNOWFLAKE_ROLE

# Performance settings
snowflake.jdbc.query-timeout=0
snowflake.jdbc.login-timeout=300
snowflake.max-connections=50
snowflake.connection-timeout=10s

# Pushdown optimizations
snowflake.pushdown.enabled=true
snowflake.aggregate-pushdown.enabled=true
snowflake.join-pushdown.enabled=true
EOF

echo "$(date): Snowflake credentials configured successfully"
%{ endif ~}

%{ if enable_polaris ~}
# Setup Polaris credentials
echo "$(date): Setting up Polaris credentials..."

POLARIS_URI=$(get-secret "${polaris_secret_arn}" "uri")
POLARIS_TOKEN_ENDPOINT=$(get-secret "${polaris_secret_arn}" "token_endpoint")
POLARIS_CLIENT_ID=$(get-secret "${polaris_secret_arn}" "client_id")
POLARIS_CLIENT_SECRET=$(get-secret "${polaris_secret_arn}" "client_secret")
POLARIS_SCOPE=$(get-secret "${polaris_secret_arn}" "scope")

# Create Polaris connection properties
sudo tee /etc/emr/credentials/polaris.properties > /dev/null <<EOF
# Polaris Connection Properties
polaris.uri=$POLARIS_URI
polaris.token.endpoint=$POLARIS_TOKEN_ENDPOINT
polaris.client.id=$POLARIS_CLIENT_ID
polaris.client.secret=$POLARIS_CLIENT_SECRET
polaris.scope=$POLARIS_SCOPE
EOF

sudo chmod 600 /etc/emr/credentials/polaris.properties

# Set environment variables
sudo tee -a /etc/environment > /dev/null <<EOF

# Polaris Credentials
export POLARIS_URI=$POLARIS_URI
export POLARIS_TOKEN_ENDPOINT=$POLARIS_TOKEN_ENDPOINT
export POLARIS_CLIENT_ID=$POLARIS_CLIENT_ID
export POLARIS_CLIENT_SECRET=$POLARIS_CLIENT_SECRET
export POLARIS_SCOPE=$POLARIS_SCOPE
EOF

# Update Trino Polaris catalog with credentials
sudo tee /etc/trino/catalog/polaris.properties > /dev/null <<EOF
# Polaris Catalog Configuration with Credentials
connector.name=iceberg
iceberg.catalog.type=rest
iceberg.rest-catalog.uri=$POLARIS_URI
iceberg.rest-catalog.security=OAUTH2
iceberg.rest-catalog.oauth2.token-endpoint=$POLARIS_TOKEN_ENDPOINT
iceberg.rest-catalog.oauth2.client-id=$POLARIS_CLIENT_ID
iceberg.rest-catalog.oauth2.client-secret=$POLARIS_CLIENT_SECRET
iceberg.rest-catalog.oauth2.scope=$POLARIS_SCOPE

# Performance settings
iceberg.query-partition-filter-required=true
iceberg.projection-pushdown-enabled=true
EOF

echo "$(date): Polaris credentials configured successfully"
%{ endif ~}

%{ if enable_ldap ~}
# Setup LDAP credentials
echo "$(date): Setting up LDAP credentials..."

LDAP_BIND_DN=$(get-secret "${ldap_secret_arn}" "bind_dn")
LDAP_BIND_PASSWORD=$(get-secret "${ldap_secret_arn}" "bind_password")
LDAP_URL=$(get-secret "${ldap_secret_arn}" "url")
LDAP_USER_BASE_DN=$(get-secret "${ldap_secret_arn}" "user_base_dn")
LDAP_GROUP_BASE_DN=$(get-secret "${ldap_secret_arn}" "group_base_dn")
LDAP_USER_SEARCH_FILTER=$(get-secret "${ldap_secret_arn}" "user_search_filter")
LDAP_GROUP_SEARCH_FILTER=$(get-secret "${ldap_secret_arn}" "group_search_filter")

# Create LDAP connection properties
sudo tee /etc/emr/credentials/ldap.properties > /dev/null <<EOF
# LDAP Connection Properties
ldap.url=$LDAP_URL
ldap.bind.dn=$LDAP_BIND_DN
ldap.bind.password=$LDAP_BIND_PASSWORD
ldap.user.base.dn=$LDAP_USER_BASE_DN
ldap.group.base.dn=$LDAP_GROUP_BASE_DN
ldap.user.search.filter=$LDAP_USER_SEARCH_FILTER
ldap.group.search.filter=$LDAP_GROUP_SEARCH_FILTER
EOF

sudo chmod 600 /etc/emr/credentials/ldap.properties

# Set environment variables
sudo tee -a /etc/environment > /dev/null <<EOF

# LDAP Credentials
export LDAP_URL=$LDAP_URL
export LDAP_BIND_DN=$LDAP_BIND_DN
export LDAP_BIND_PASSWORD=$LDAP_BIND_PASSWORD
export LDAP_USER_BASE_DN=$LDAP_USER_BASE_DN
export LDAP_GROUP_BASE_DN=$LDAP_GROUP_BASE_DN
EOF

# Configure Trino LDAP authentication
sudo tee /etc/trino/config.properties.ldap >> /dev/null <<EOF

# LDAP Authentication Configuration
http-server.authentication.type=PASSWORD
http-server.authentication.password.user-mapping.pattern=(.*)@.*
authentication.ldap.url=$LDAP_URL
authentication.ldap.user-bind-pattern=$${USER}@yourcompany.com
authentication.ldap.user-base-dn=$LDAP_USER_BASE_DN
authentication.ldap.group-auth-pattern=(&(objectClass=group)(member=$${USER}))
EOF

echo "$(date): LDAP credentials configured successfully"
%{ endif ~}

%{ if enable_hive ~}
# Setup Hive Metastore credentials
echo "$(date): Setting up Hive Metastore credentials..."

HIVE_DB_USERNAME=$(get-secret "${hive_secret_arn}" "db_username")
HIVE_DB_PASSWORD=$(get-secret "${hive_secret_arn}" "db_password")
HIVE_METASTORE_URI=$(get-secret "${hive_secret_arn}" "metastore_uri")

# Create Hive connection properties
sudo tee /etc/emr/credentials/hive.properties > /dev/null <<EOF
# Hive Metastore Connection Properties
hive.metastore.uris=$HIVE_METASTORE_URI
hive.db.username=$HIVE_DB_USERNAME
hive.db.password=$HIVE_DB_PASSWORD
EOF

sudo chmod 600 /etc/emr/credentials/hive.properties

# Set environment variables
sudo tee -a /etc/environment > /dev/null <<EOF

# Hive Metastore Credentials
export HIVE_METASTORE_URIS=$HIVE_METASTORE_URI
export HIVE_DB_USERNAME=$HIVE_DB_USERNAME
export HIVE_DB_PASSWORD=$HIVE_DB_PASSWORD
EOF

echo "$(date): Hive Metastore credentials configured successfully"
%{ endif ~}

# Create credential validation script
sudo tee /usr/local/bin/validate-credentials > /dev/null <<'EOF'
#!/bin/bash

echo "Validating credential configuration..."

%{ if enable_snowflake ~}
echo "Testing Snowflake connectivity..."
if [ -f /etc/emr/credentials/snowflake.properties ]; then
    source /etc/emr/credentials/snowflake.properties
    python3 -c "
import snowflake.connector
try:
    conn = snowflake.connector.connect(
        user='$snowflake.user',
        password='$snowflake.password',
        account='$snowflake.account',
        warehouse='$snowflake.warehouse',
        database='$snowflake.database',
        schema='$snowflake.schema'
    )
    conn.cursor().execute('SELECT 1')
    print('[OK] Snowflake connection successful')
    conn.close()
except Exception as e:
    print(f'[ERROR] Snowflake connection failed: {e}')
" 2>/dev/null || echo "[WARNING] Snowflake Python connector not available, skipping test"
else
    echo "[ERROR] Snowflake credentials not found"
fi
%{ endif ~}

%{ if enable_polaris ~}
echo "Testing Polaris connectivity..."
if [ -f /etc/emr/credentials/polaris.properties ]; then
    echo "[OK] Polaris credentials configured"
    # Note: Full Polaris connectivity test requires REST API call
else
    echo "[ERROR] Polaris credentials not found"
fi
%{ endif ~}

%{ if enable_ldap ~}
echo "Testing LDAP connectivity..."
if [ -f /etc/emr/credentials/ldap.properties ]; then
    source /etc/emr/credentials/ldap.properties
    ldapsearch -x -H "$ldap.url" -D "$ldap.bind.dn" -w "$ldap.bind.password" -b "$ldap.user.base.dn" -s base dn >/dev/null 2>&1
    if [ $? -eq 0 ]; then
        echo "[OK] LDAP connection successful"
    else
        echo "[ERROR] LDAP connection failed"
    fi
else
    echo "[ERROR] LDAP credentials not found"
fi
%{ endif ~}

%{ if enable_hive ~}
echo "Testing Hive Metastore connectivity..."
if [ -f /etc/emr/credentials/hive.properties ]; then
    echo "[OK] Hive Metastore credentials configured"
    # Note: Full Hive test requires metastore client
else
    echo "[ERROR] Hive Metastore credentials not found"
fi
%{ endif ~}

echo "Credential validation completed"
EOF

sudo chmod +x /usr/local/bin/validate-credentials

# Create credential helper for applications
sudo tee /usr/local/bin/load-credentials > /dev/null <<'EOF'
#!/bin/bash
# Load credentials into current shell environment

source /etc/environment 2>/dev/null || true

# Load specific credential files if they exist
%{ if enable_snowflake ~}
[ -f /etc/emr/credentials/snowflake.properties ] && source /etc/emr/credentials/snowflake.properties
%{ endif ~}

%{ if enable_polaris ~}
[ -f /etc/emr/credentials/polaris.properties ] && source /etc/emr/credentials/polaris.properties
%{ endif ~}

%{ if enable_ldap ~}
[ -f /etc/emr/credentials/ldap.properties ] && source /etc/emr/credentials/ldap.properties
%{ endif ~}

%{ if enable_hive ~}
[ -f /etc/emr/credentials/hive.properties ] && source /etc/emr/credentials/hive.properties
%{ endif ~}

echo "Credentials loaded into environment"
EOF

sudo chmod +x /usr/local/bin/load-credentials

# Set proper ownership and permissions
sudo chown -R root:hadoop /etc/emr/credentials
sudo chmod -R 640 /etc/emr/credentials/*.properties 2>/dev/null || true

echo "$(date): Credentials setup completed successfully"
echo "$(date): Use 'validate-credentials' to test connections"
echo "$(date): Use 'load-credentials' to load credentials in scripts"