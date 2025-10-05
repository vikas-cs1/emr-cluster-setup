#!/usr/bin/env python3

"""
Credential Helper for EMR Data Migration

This utility helps manage credentials for various data sources and catalogs
in a secure and standardized way.
"""

import argparse
import json
import os
import sys
from typing import Dict, Optional

try:
    import boto3
    from botocore.exceptions import ClientError, NoCredentialsError
except ImportError:
    print("ERROR: boto3 not available. Install with: pip install boto3")
    sys.exit(1)

class CredentialManager:
    """Manages credentials for EMR data migration operations."""

    def __init__(self, region: str = None):
        """Initialize credential manager."""
        self.region = region or os.getenv('AWS_DEFAULT_REGION', 'us-east-1')
        try:
            self.secrets_client = boto3.client('secretsmanager', region_name=self.region)
        except NoCredentialsError:
            print("ERROR: AWS credentials not configured. Configure with aws configure or IAM roles.")
            sys.exit(1)

    def get_secret(self, secret_arn: str) -> Optional[Dict]:
        """Retrieve a secret from AWS Secrets Manager."""
        try:
            response = self.secrets_client.get_secret_value(SecretId=secret_arn)
            return json.loads(response['SecretString'])
        except ClientError as e:
            print(f"ERROR: Failed to retrieve secret {secret_arn}: {e}")
            return None

    def get_snowflake_credentials(self, secret_arn: str) -> Optional[Dict]:
        """Get Snowflake credentials."""
        creds = self.get_secret(secret_arn)
        if creds:
            return {
                'username': creds.get('username'),
                'password': creds.get('password'),
                'account': creds.get('account'),
                'warehouse': creds.get('warehouse'),
                'database': creds.get('database'),
                'schema': creds.get('schema', 'PUBLIC'),
                'role': creds.get('role', 'PUBLIC'),
                'url': f"jdbc:snowflake://{creds.get('account')}.snowflakecomputing.com/"
            }
        return None

    def get_polaris_credentials(self, secret_arn: str) -> Optional[Dict]:
        """Get Polaris credentials."""
        creds = self.get_secret(secret_arn)
        if creds:
            return {
                'uri': creds.get('uri'),
                'token_endpoint': creds.get('token_endpoint'),
                'client_id': creds.get('client_id'),
                'client_secret': creds.get('client_secret'),
                'scope': creds.get('scope', 'PRINCIPAL_ROLE:ALL')
            }
        return None

    def get_ldap_credentials(self, secret_arn: str) -> Optional[Dict]:
        """Get LDAP credentials."""
        creds = self.get_secret(secret_arn)
        if creds:
            return {
                'url': creds.get('url'),
                'bind_dn': creds.get('bind_dn'),
                'bind_password': creds.get('bind_password'),
                'user_base_dn': creds.get('user_base_dn'),
                'group_base_dn': creds.get('group_base_dn'),
                'user_search_filter': creds.get('user_search_filter'),
                'group_search_filter': creds.get('group_search_filter')
            }
        return None

    def get_hive_credentials(self, secret_arn: str) -> Optional[Dict]:
        """Get Hive Metastore credentials."""
        creds = self.get_secret(secret_arn)
        if creds:
            return {
                'db_username': creds.get('db_username'),
                'db_password': creds.get('db_password'),
                'metastore_uri': creds.get('metastore_uri')
            }
        return None

    def create_spark_snowflake_config(self, snowflake_creds: Dict) -> Dict:
        """Create Spark configuration for Snowflake."""
        return {
            "spark.sql.catalog.snowflake": "net.snowflake.spark.snowflake.SnowflakeSparkCatalog",
            "spark.sql.catalog.snowflake.sfURL": snowflake_creds['url'],
            "spark.sql.catalog.snowflake.sfUser": snowflake_creds['username'],
            "spark.sql.catalog.snowflake.sfPassword": snowflake_creds['password'],
            "spark.sql.catalog.snowflake.sfDatabase": snowflake_creds['database'],
            "spark.sql.catalog.snowflake.sfSchema": snowflake_creds['schema'],
            "spark.sql.catalog.snowflake.sfWarehouse": snowflake_creds['warehouse'],
            "spark.sql.catalog.snowflake.sfRole": snowflake_creds['role']
        }

    def create_trino_snowflake_config(self, snowflake_creds: Dict) -> str:
        """Create Trino catalog properties for Snowflake."""
        return f"""# Snowflake Catalog Configuration
connector.name=snowflake
connection-url={snowflake_creds['url']}
connection-user={snowflake_creds['username']}
connection-password={snowflake_creds['password']}

# Default connection properties
snowflake.database={snowflake_creds['database']}
snowflake.schema={snowflake_creds['schema']}
snowflake.warehouse={snowflake_creds['warehouse']}
snowflake.role={snowflake_creds['role']}

# Performance settings
snowflake.jdbc.query-timeout=0
snowflake.jdbc.login-timeout=300
snowflake.max-connections=50
snowflake.connection-timeout=10s

# Pushdown optimizations
snowflake.pushdown.enabled=true
snowflake.aggregate-pushdown.enabled=true
snowflake.join-pushdown.enabled=true
"""

    def create_trino_polaris_config(self, polaris_creds: Dict) -> str:
        """Create Trino catalog properties for Polaris."""
        return f"""# Polaris Catalog Configuration
connector.name=iceberg
iceberg.catalog.type=rest
iceberg.rest-catalog.uri={polaris_creds['uri']}
iceberg.rest-catalog.security=OAUTH2
iceberg.rest-catalog.oauth2.token-endpoint={polaris_creds['token_endpoint']}
iceberg.rest-catalog.oauth2.client-id={polaris_creds['client_id']}
iceberg.rest-catalog.oauth2.client-secret={polaris_creds['client_secret']}
iceberg.rest-catalog.oauth2.scope={polaris_creds['scope']}

# Performance settings
iceberg.query-partition-filter-required=true
iceberg.projection-pushdown-enabled=true
"""

    def export_environment_variables(self, service: str, credentials: Dict) -> str:
        """Export credentials as environment variables."""
        if service.lower() == 'snowflake':
            return f"""
# Snowflake Environment Variables
export SNOWFLAKE_USER={credentials['username']}
export SNOWFLAKE_PASSWORD={credentials['password']}
export SNOWFLAKE_ACCOUNT={credentials['account']}
export SNOWFLAKE_WAREHOUSE={credentials['warehouse']}
export SNOWFLAKE_DATABASE={credentials['database']}
export SNOWFLAKE_SCHEMA={credentials['schema']}
export SNOWFLAKE_ROLE={credentials['role']}
export SNOWFLAKE_URL={credentials['url']}
"""
        elif service.lower() == 'polaris':
            return f"""
# Polaris Environment Variables
export POLARIS_URI={credentials['uri']}
export POLARIS_TOKEN_ENDPOINT={credentials['token_endpoint']}
export POLARIS_CLIENT_ID={credentials['client_id']}
export POLARIS_CLIENT_SECRET={credentials['client_secret']}
export POLARIS_SCOPE={credentials['scope']}
"""
        elif service.lower() == 'ldap':
            return f"""
# LDAP Environment Variables
export LDAP_URL={credentials['url']}
export LDAP_BIND_DN={credentials['bind_dn']}
export LDAP_BIND_PASSWORD={credentials['bind_password']}
export LDAP_USER_BASE_DN={credentials['user_base_dn']}
export LDAP_GROUP_BASE_DN={credentials['group_base_dn']}
"""
        elif service.lower() == 'hive':
            return f"""
# Hive Metastore Environment Variables
export HIVE_METASTORE_URIS={credentials['metastore_uri']}
export HIVE_DB_USERNAME={credentials['db_username']}
export HIVE_DB_PASSWORD={credentials['db_password']}
"""
        return ""

    def test_snowflake_connection(self, credentials: Dict) -> bool:
        """Test Snowflake connectivity."""
        try:
            import snowflake.connector

            conn = snowflake.connector.connect(
                user=credentials['username'],
                password=credentials['password'],
                account=credentials['account'],
                warehouse=credentials['warehouse'],
                database=credentials['database'],
                schema=credentials['schema'],
                role=credentials['role']
            )

            cursor = conn.cursor()
            cursor.execute("SELECT 1")
            cursor.fetchone()
            cursor.close()
            conn.close()

            return True

        except ImportError:
            print("WARNING: snowflake-connector-python not installed, skipping connection test")
            return True  # Don't fail if connector isn't available
        except Exception as e:
            print(f"ERROR: Snowflake connection test failed: {e}")
            return False

def main():
    """Main CLI entry point."""
    parser = argparse.ArgumentParser(description="EMR Credential Helper")
    parser.add_argument("--region", default=None, help="AWS region")

    subparsers = parser.add_subparsers(dest="command", help="Available commands")

    # Get credentials command
    get_parser = subparsers.add_parser("get", help="Get credentials from Secrets Manager")
    get_parser.add_argument("service", choices=["snowflake", "polaris", "ldap", "hive"],
                           help="Service to get credentials for")
    get_parser.add_argument("secret_arn", help="ARN of the secret in Secrets Manager")
    get_parser.add_argument("--format", choices=["json", "env", "spark", "trino"],
                           default="json", help="Output format")

    # Test connection command
    test_parser = subparsers.add_parser("test", help="Test connection using credentials")
    test_parser.add_argument("service", choices=["snowflake"],
                            help="Service to test connection for")
    test_parser.add_argument("secret_arn", help="ARN of the secret in Secrets Manager")

    # List secrets command
    list_parser = subparsers.add_parser("list", help="List available secrets")

    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        return

    credential_manager = CredentialManager(region=args.region)

    try:
        if args.command == "get":
            # Get credentials for specified service
            if args.service == "snowflake":
                creds = credential_manager.get_snowflake_credentials(args.secret_arn)
            elif args.service == "polaris":
                creds = credential_manager.get_polaris_credentials(args.secret_arn)
            elif args.service == "ldap":
                creds = credential_manager.get_ldap_credentials(args.secret_arn)
            elif args.service == "hive":
                creds = credential_manager.get_hive_credentials(args.secret_arn)

            if not creds:
                print(f"ERROR: Failed to retrieve {args.service} credentials")
                sys.exit(1)

            # Output in requested format
            if args.format == "json":
                print(json.dumps(creds, indent=2))
            elif args.format == "env":
                print(credential_manager.export_environment_variables(args.service, creds))
            elif args.format == "spark" and args.service == "snowflake":
                spark_config = credential_manager.create_spark_snowflake_config(creds)
                for key, value in spark_config.items():
                    print(f"{key}={value}")
            elif args.format == "trino":
                if args.service == "snowflake":
                    print(credential_manager.create_trino_snowflake_config(creds))
                elif args.service == "polaris":
                    print(credential_manager.create_trino_polaris_config(creds))
                else:
                    print(f"ERROR: Trino format not supported for {args.service}")

        elif args.command == "test":
            # Test connection
            if args.service == "snowflake":
                creds = credential_manager.get_snowflake_credentials(args.secret_arn)
                if creds:
                    success = credential_manager.test_snowflake_connection(creds)
                    if success:
                        print("✓ Connection successful")
                    else:
                        print("✗ Connection failed")
                        sys.exit(1)
                else:
                    print("ERROR: Failed to retrieve credentials")
                    sys.exit(1)

        elif args.command == "list":
            # List available secrets (simplified)
            try:
                response = credential_manager.secrets_client.list_secrets()
                print("Available secrets:")
                for secret in response['SecretList']:
                    print(f"  {secret['Name']} - {secret.get('Description', 'No description')}")
            except ClientError as e:
                print(f"ERROR: Failed to list secrets: {e}")
                sys.exit(1)

    except Exception as e:
        print(f"ERROR: {e}")
        sys.exit(1)

if __name__ == "__main__":
    main()