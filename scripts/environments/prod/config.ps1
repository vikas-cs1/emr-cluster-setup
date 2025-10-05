# PROD Environment Configuration
# This file contains all prod-specific settings

$Config = @{
    # Environment Settings
    Environment = "prod"
    EnvironmentTag = "production"
    
    # AWS Settings
    Region = "ap-southeast-1"
    AccountId = ""  # Will be auto-detected
    
    # Resource Naming
    ProjectName = "iceberg-data-migration"
    KeyPairName = "ambari-emr-prod-key"
    S3BucketName = "ambari-im-emr-prod-ap-southeast-1"
    
    # IAM Settings  
    PolicyName = "ambari-emr-prod-deployment-policy"
    DefaultUsername = "ambari-emr-prod-user"
    
    # Terraform Settings
    TerraformVarsFile = "environments\prod\terraform.tfvars"
    BackendConfig = @{
        bucket = "ambari-im-emr-prod-ap-southeast-1"
        key    = "terraform/prod/terraform.tfstate"
        region = "ap-southeast-1"
    }
    
    # Cluster Configuration
    EMR = @{
        InstanceTypes = @{
            Master = "m5.2xlarge"
            Core   = "m5.xlarge" 
            Task   = "m5.xlarge"
        }
        InstanceCounts = @{
            Core = 3
            Task = 2
        }
        ReleaseLabel = "emr-6.15.0"
        LogUri = "s3://ambari-im-emr-prod-ap-southeast-1/emr-logs/"
    }
    
    # Networking
    Network = @{
        VpcCidr = "10.1.0.0/16"
        PublicSubnetCidrs = @("10.1.1.0/24", "10.1.2.0/24")
        PrivateSubnetCidrs = @("10.1.11.0/24", "10.1.12.0/24")
    }
    
    # Feature Flags
    Features = @{
        EnableHive = $true
        EnableBastion = $true
        EnableAutoScaling = $true
        EnableSpotInstances = $false  # Use on-demand for prod stability
    }
    
    # Tagging Strategy
    Tags = @{
        Environment = "prod"
        Project = "iceberg-data-migration" 
        Owner = "data-team"
        CostCenter = "production"
        AutoShutdown = "disabled"
        BackupRequired = "daily"
        MonitoringLevel = "enhanced"
    }
}

# Export configuration
return $Config