# Ambari EMR Infrastructure Architecture

## Overview

This document describes the architecture of the production-grade EMR infrastructure designed for multi-catalog data processing with Trino and Spark 3.5, featuring comprehensive Iceberg support.

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────────────────────────┐
│                                     AWS Cloud                                              │
│                                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────────────────────┐  │
│  │                                    VPC                                            │  │
│  │                                                                                   │  │
│  │  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐                    │  │
│  │  │   Public Subnet │  │   Public Subnet │  │   Public Subnet │                    │  │
│  │  │       AZ-a      │  │       AZ-b      │  │       AZ-c      │                    │  │
│  │  │   ┌─────────┐   │  │   ┌─────────┐   │  │   ┌─────────┐   │                    │  │
│  │  │   │   NAT   │   │  │   │   NAT   │   │  │   │   NAT   │   │                    │  │
│  │  │   │ Gateway │   │  │   │ Gateway │   │  │   │ Gateway │   │                    │  │
│  │  │   └─────────┘   │  │   └─────────┘   │  │   └─────────┘   │                    │  │
│  │  └─────────────────┘  └─────────────────┘  └─────────────────┘                    │  │
│  │           │                     │                     │                           │  │
│  │  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐                    │  │
│  │  │  Private Subnet │  │  Private Subnet │  │  Private Subnet │                    │  │
│  │  │      AZ-a       │  │      AZ-b       │  │      AZ-c       │                    │  │
│  │  │                 │  │                 │  │                 │  ┌──────────────┐  │  │
│  │  │  ┌────────────┐ │  │  ┌────────────┐ │  │  ┌────────────┐ │  │              │  │  │
│  │  │  │EMR Master  │ │  │  │EMR Core    │ │  │  │EMR Core    │ │  │   Security   │  │  │
│  │  │  │   Node     │ │  │  │   Nodes    │ │  │  │   Nodes    │ │  │    Groups    │  │  │
│  │  │  │            │ │  │  │            │ │  │  │            │ │  │              │  │  │
│  │  │  │ - Trino    │ │  │  │ - Workers  │ │  │  │ - Workers  │ │  │ - EMR Master │  │  │
│  │  │  │ - Spark    │ │  │  │ - Data     │ │  │  │ - Data     │ │  │ - EMR Slave  │  │  │
│  │  │  │ - Hive MS  │ │  │  │   Nodes    │ │  │  │   Nodes    │ │  │ - Service    │  │  │
│  │  │  │ - Jupyter  │ │  │  └────────────┘ │  │  └────────────┘ │  │   Access     │  │  │
│  │  │  │ - YARN RM  │ │  │                 │  │                 │  └──────────────┘  │  │
│  │  │  └────────────┘ │  │                 │  │                 │                    │  │
│  │  │                 │  │                 │  │                 │                    │  │
│  │  │  ┌────────────┐ │  │  ┌────────────┐ │  │  ┌────────────┐ │                    │  │
│  │  │  │Task Nodes  │ │  │  │Task Nodes  │ │  │  │Task Nodes  │ │                    │  │
│  │  │  │(Auto Scale)│ │  │  │(Auto Scale)│ │  │  │(Auto Scale)│ │                    │  │
│  │  │  └────────────┘ │  │  └────────────┘ │  │  └────────────┘ │                    │  │
│  │  └─────────────────┘  └─────────────────┘  └─────────────────┘                    │  │
│  └─────────────────────────────────────────────────────────────────────────────────────┘  │
│                                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────────────────────┐  │
│  │                                External Services                                      │  │
│  │                                                                                       │  │
│  │  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐                │  │
│  │  │     S3      │  │AWS Glue Data│  │ CloudWatch  │  │   Secrets   │                │  │
│  │  │   Storage   │  │   Catalog   │  │   Logging   │  │  Manager    │                │  │
│  │  │             │  │             │  │ Monitoring  │  │             │                │  │
│  │  │- Warehouse  │  │- Metadata   │  │- Metrics    │  │- Credentials│                │  │
│  │  │- Logs       │  │- Schema     │  │- Alerts     │  │- Keys       │                │  │
│  │  │- Configs    │  │- Partitions │  │- Dashboards │  │- Certs      │                │  │
│  │  └─────────────┘  └─────────────┘  └─────────────┘  └─────────────┘                │  │
│  └─────────────────────────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────────────────────┐
│                                External Data Sources                                        │
│                                                                                             │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐                      │
│  │  Snowflake  │  │   Polaris   │  │ Traditional │  │    LDAP     │                      │
│  │  Database   │  │  Catalog    │  │    Hive     │  │   Server    │                      │
│  │             │  │             │  │ Metastore   │  │             │                      │
│  │- Analytics  │  │- Governance │  │- Legacy     │  │- Users      │                      │
│  │- Warehouse  │  │- Lineage    │  │- Metadata   │  │- Groups     │                      │
│  │- Compute    │  │- Policies   │  │- Tables     │  │- Auth       │                      │
│  └─────────────┘  └─────────────┘  └─────────────┘  └─────────────┘                      │
└─────────────────────────────────────────────────────────────────────────────────────────┘
```

## Core Components

### 1. Network Infrastructure
- **VPC**: Isolated network environment across 3 availability zones
- **Public Subnets**: Host NAT Gateways for outbound internet access
- **Private Subnets**: Host EMR cluster nodes for security
- **Security Groups**: Fine-grained network access control
- **VPC Endpoints**: Direct access to S3 and DynamoDB without internet routing

### 2. EMR Cluster Architecture

#### Master Node
- **Instance Type**: m5.2xlarge (production) / m5.xlarge (development)
- **Services**:
  - Trino Coordinator (port 8443 HTTPS)
  - Spark Driver and History Server (port 18080)
  - Hive Metastore (port 9083)
  - YARN ResourceManager (port 8088)
  - HDFS NameNode (port 9870)
  - JupyterHub (port 9443)

#### Core Nodes
- **Instance Type**: m5.xlarge (configurable)
- **Count**: 2-5 nodes based on environment
- **Services**:
  - Trino Workers
  - Spark Executors
  - YARN NodeManager
  - HDFS DataNodes

#### Task Nodes (Auto-scaling)
- **Instance Type**: m5.large (configurable)
- **Count**: 0-50 nodes with auto-scaling
- **Purpose**: Handle variable workloads
- **Scaling Metrics**: YARN memory utilization

### 3. Data Catalogs

#### Hive Metastore
- **Purpose**: Traditional metadata management
- **Storage**: Local MySQL/MariaDB
- **Integration**: Direct JDBC connection
- **Use Cases**: Legacy table access, development

#### AWS Glue Catalog
- **Purpose**: Cloud-native metadata service
- **Integration**: AWS SDK and Glue APIs
- **Features**: Schema evolution, automatic discovery
- **Use Cases**: Production data lakes, compliance

#### Polaris Catalog
- **Purpose**: Universal catalog with governance
- **Integration**: REST API
- **Features**: Multi-engine support, lineage tracking
- **Use Cases**: Enterprise governance, data mesh

#### Snowflake Catalog
- **Purpose**: Direct warehouse access
- **Integration**: JDBC connector
- **Features**: Push-down optimizations
- **Use Cases**: Analytics workloads, data sharing

### 4. Security Architecture

#### Authentication
- **LDAP Integration**: Enterprise user authentication
- **SSL/TLS**: End-to-end encryption
- **Certificate Management**: Automated certificate generation

#### Authorization
- **Role-Based Access Control (RBAC)**: Fine-grained permissions
- **Multi-level Security**: Catalog, schema, table, and column level
- **Group Mapping**: LDAP groups to Trino roles

#### Encryption
- **At Rest**: S3 server-side encryption, EBS encryption
- **In Transit**: TLS 1.2+ for all communications
- **Key Management**: AWS KMS integration

### 5. Monitoring and Observability

#### Metrics Collection
- **CloudWatch Agent**: System and application metrics
- **Custom Metrics**: Trino and Spark specific metrics
- **JMX Monitoring**: JVM and service health

#### Logging
- **Structured Logging**: JSON format for parsing
- **Log Aggregation**: CloudWatch Logs
- **Log Rotation**: Automated cleanup
- **Security Logging**: Authentication and authorization events

#### Alerting
- **Performance Metrics**: Query latency, resource utilization
- **Error Monitoring**: Failed queries, service failures
- **Capacity Planning**: Storage and compute utilization

## Data Flow Architecture

### Query Processing Flow
```
User Query → Trino Coordinator → Catalog Service → Data Source
                ↓
Query Plan → Trino Workers → S3/Iceberg → Results
                ↓
Response → User Client
```

### Spark Job Flow
```
Spark Application → YARN ResourceManager → NodeManagers
                        ↓
Executor Allocation → Data Processing → Iceberg Write
                        ↓
History Server ← Completion → S3 Logs
```

### Data Ingestion Flow
```
Source System → Spark Streaming/Batch → Iceberg Tables → Catalog Registration
                        ↓
Schema Evolution → Governance Policies → Data Availability
```

## Storage Architecture

### Apache Iceberg Integration
- **Table Format**: ACID compliance, schema evolution
- **Partitioning**: Dynamic partitioning strategies
- **Time Travel**: Historical data access
- **Optimization**: Automatic compaction, file management

### S3 Storage Layout
```
s3://bucket/
├── warehouse/
│   ├── database1/
│   │   ├── table1/
│   │   └── table2/
│   └── database2/
├── logs/
│   ├── emr-logs/
│   ├── spark-logs/
│   └── trino-logs/
├── configs/
│   ├── trino/
│   ├── spark/
│   └── auth/
└── certificates/
    ├── public/
    └── private/
```

## High Availability and Disaster Recovery

### Availability Design
- **Multi-AZ Deployment**: Nodes distributed across 3 AZs
- **Auto-scaling**: Automatic capacity adjustment
- **Health Monitoring**: Automated failure detection
- **Service Recovery**: Automatic restart policies

### Backup Strategy
- **Configuration Backup**: Automated cluster configuration backup
- **Data Backup**: Iceberg snapshot management
- **Point-in-Time Recovery**: Table-level time travel
- **Cross-Region Replication**: Optional for critical data

## Performance Optimization

### Query Optimization
- **Cost-Based Optimizer**: Intelligent query planning
- **Predicate Pushdown**: Filter optimization
- **Columnar Processing**: Vectorized execution
- **Dynamic Filtering**: Runtime optimization

### Resource Management
- **Memory Management**: Adaptive memory allocation
- **CPU Optimization**: Multi-threaded processing
- **I/O Optimization**: Efficient data access patterns
- **Network Optimization**: Reduced data movement

### Auto-scaling Strategy
- **Predictive Scaling**: Workload pattern analysis
- **Reactive Scaling**: Real-time resource adjustment
- **Cost Optimization**: Spot instance integration
- **Performance SLA**: Latency-based scaling

## Security Compliance

### Data Governance
- **Data Classification**: Automated tagging
- **Access Auditing**: Comprehensive audit logs
- **Data Lineage**: End-to-end tracking
- **Compliance Reporting**: Automated compliance checks

### Regulatory Compliance
- **GDPR**: Data privacy controls
- **SOX**: Financial data protection
- **HIPAA**: Healthcare data security
- **PCI DSS**: Payment card data security

## Operational Procedures

### Deployment Process
1. Infrastructure provisioning via Terraform
2. Automated configuration management
3. Health validation and testing
4. Service endpoint verification
5. Security validation

### Maintenance Windows
- **Scheduled Maintenance**: Monthly patching
- **Emergency Patches**: Security-critical updates
- **Capacity Planning**: Quarterly reviews
- **Performance Tuning**: Ongoing optimization

### Incident Response
- **Monitoring**: 24/7 automated monitoring
- **Alerting**: Multi-channel notifications
- **Escalation**: Tiered response procedures
- **Recovery**: Automated failover mechanisms

This architecture provides a robust, scalable, and secure foundation for enterprise-grade data processing with multi-catalog support and comprehensive governance capabilities.