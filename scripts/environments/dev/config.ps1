# DEV Environment Configuration
# This file contains all dev-specific settings

$Config = @{
    # Environment Settings
    Environment = "dev"
    EnvironmentTag = "development"
    
    # AWS Settings
    Region = "ap-southeast-1"
    AccountId = ""  # Will be auto-detected
    
    # Resource Naming
    ProjectName = "iceberg-data-migration"
    KeyPairName = "ambari-emr-dev-key"
    S3BucketName = "ambari-im-emr-dev-ap-southeast-1"
    
    # IAM Settings  
    PolicyName = "ambari-emr-deployment-policy"
    DefaultUsername = "ambari-emr-user"
    
    # Terraform Settings
    TerraformVarsFile = "environments\dev\terraform.tfvars"
    BackendConfig = @{
        bucket = "ambari-im-emr-dev-ap-southeast-1"
        key    = "terraform/dev/terraform.tfstate"
        region = "ap-southeast-1"
    }
    
    # Cluster Configuration
    EMR = @{
        InstanceTypes = @{
            Master = "m5.xlarge"
            Core   = "m5.xlarge"  # m5.large not available in ap-southeast-1
            Task   = "m5.xlarge"  # m5.large not available in ap-southeast-1
        }
        InstanceCounts = @{
            Core = 2
            Task = 0
        }
        ReleaseLabel = "emr-6.15.0"
        LogUri = "s3://ambari-im-emr-dev-ap-southeast-1/emr-logs/"
    }
    
    # Networking
    Network = @{
        VpcCidr = "10.0.0.0/16"
        PublicSubnetCidrs = @("10.0.1.0/24", "10.0.2.0/24")
        PrivateSubnetCidrs = @("10.0.11.0/24", "10.0.12.0/24")
    }
    
    # Feature Flags
    Features = @{
        EnableHive = $true
        EnableBastion = $true
        EnableAutoScaling = $false
        EnableSpotInstances = $true
    }
    
    # Tagging Strategy
    Tags = @{
        Environment = "dev"
        Project = "iceberg-data-migration" 
        Owner = "data-team"
        CostCenter = "engineering"
        AutoShutdown = "enabled"
    }
}

# Export configuration
return $Config