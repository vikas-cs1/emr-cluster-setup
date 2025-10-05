# Incremental Deployment Guide

This guide explains how to use the feature toggle system for incremental development and deployment.

## Feature Toggle System

The infrastructure uses feature flags to enable/disable components incrementally:

### Available Features

| Feature | Description | Dependencies |
|---------|-------------|--------------|
| `external_hive` | External Hive Metastore on ECS | None |
| `iceberg` | Apache Iceberg table format support | `external_hive` |
| `trino_catalog` | Advanced Trino catalog configuration | `external_hive` |
| `ldap_auth` | LDAP authentication for Trino | None |

## Deployment Phases

### Phase 1: Basic EMR + External Hive
```bash
./scripts/deploy-incremental.sh dev external_hive
```

**What gets deployed:**
- Basic EMR cluster
- ECS-hosted Hive Metastore (single node)
- PostgreSQL RDS for metadata
- S3 warehouse location

**Validation:**
- EMR cluster is healthy
- Hive Metastore is accessible from EMR
- Can create/query tables via Hive

### Phase 2: Add Iceberg Support
```bash
./scripts/deploy-incremental.sh dev external_hive,iceberg
```

**What gets added:**
- Iceberg libraries in EMR
- Iceberg catalog configuration
- Enhanced Spark configuration

**Validation:**
- Can create Iceberg tables
- Can read/write Iceberg data
- Time travel queries work

### Phase 3: Advanced Trino Catalogs
```bash
./scripts/deploy-incremental.sh dev external_hive,iceberg,trino_catalog
```

**What gets added:**
- Multi-catalog Trino configuration
- Catalog-specific security settings
- Advanced connector configurations

**Validation:**
- Multiple catalogs accessible
- Cross-catalog queries work
- Performance is acceptable

### Phase 4: Production Security
```bash
./scripts/deploy-incremental.sh prod external_hive,iceberg,trino_catalog,ldap_auth
```

**What gets added:**
- LDAP authentication
- Role-based access control
- Enhanced security groups

## Testing Strategy

### 1. Infrastructure Testing
```bash
# Validate Terraform configuration
terraform validate

# Plan without applying
terraform plan -var-file=environments/dev/terraform.tfvars

# Check resources exist
aws ecs describe-clusters --cluster-name ambari-emr-infra-dev-hive-cluster
```

### 2. Application Testing

#### Hive Connectivity Test
```sql
-- Connect to Hive via Beeline
beeline -u "jdbc:hive2://HIVE_METASTORE_URI:10000"

-- Create test table
CREATE TABLE test_table (id INT, name STRING) STORED AS PARQUET;
INSERT INTO test_table VALUES (1, 'test');
SELECT * FROM test_table;
```

#### Iceberg Functionality Test
```sql
-- Create Iceberg table
CREATE TABLE test_iceberg (
    id INT,
    data STRING,
    created_at TIMESTAMP
) USING ICEBERG;

-- Test time travel
SELECT * FROM test_iceberg TIMESTAMP AS OF '2024-01-01 10:00:00';
```

#### Trino Multi-Catalog Test
```sql
-- Query across catalogs
SELECT h.id, i.data
FROM hive.default.test_table h
JOIN iceberg.default.test_iceberg i ON h.id = i.id;
```

## Rollback Strategy

### Quick Rollback
```bash
# Disable problematic features
./scripts/deploy-incremental.sh dev external_hive

# Or rollback to previous state
terraform apply -var-file=previous_working_config.tfvars
```

### Infrastructure Rollback
```bash
# Destroy specific resources
terraform destroy -target=module.external_hive

# Full environment destruction (last resort)
terraform destroy -var-file=environments/dev/terraform.tfvars
```

## Monitoring and Observability

### Key Metrics to Monitor

1. **ECS Hive Metastore**
   - Container health checks
   - Response time
   - Connection count
   - Memory usage

2. **RDS PostgreSQL**
   - Connection count
   - Query performance
   - Storage usage
   - CPU utilization

3. **EMR Cluster**
   - Node health
   - Application status
   - Job success rates
   - Resource utilization

### CloudWatch Dashboards

Custom dashboards are automatically created for:
- ECS service health
- RDS performance
- EMR cluster metrics
- Application-specific logs

## Troubleshooting

### Common Issues

#### 1. Hive Metastore Connection Failed
```bash
# Check ECS service status
aws ecs describe-services --cluster hive-cluster --services hive-metastore

# Check ALB health
aws elbv2 describe-target-health --target-group-arn TARGET_GROUP_ARN

# Check security groups
aws ec2 describe-security-groups --group-ids sg-xxx
```

#### 2. RDS Connection Issues
```bash
# Test database connectivity
psql -h RDS_ENDPOINT -p 5432 -U hiveuser -d hivemetastore

# Check RDS security groups
aws rds describe-db-instances --db-instance-identifier hive-metastore
```

#### 3. EMR Bootstrap Failures
```bash
# Check bootstrap logs
aws s3 cp s3://your-bucket/logs/EMR_CLUSTER_ID/node/bootstrap-actions/ . --recursive

# Check EMR step logs
aws emr describe-step --cluster-id CLUSTER_ID --step-id STEP_ID
```

## Best Practices

1. **Always test in dev first** - Never skip the development phase
2. **One feature at a time** - Don't enable multiple features simultaneously
3. **Validate each phase** - Run tests before proceeding to the next phase
4. **Monitor after deployment** - Watch metrics for at least 24 hours
5. **Have rollback ready** - Keep previous working configuration handy
6. **Document changes** - Update runbooks and documentation

## Security Considerations

- Use AWS Secrets Manager for database passwords in production
- Enable VPC Flow Logs for network monitoring
- Regular security group audits
- Database encryption at rest and in transit
- Regular backup testing and validation