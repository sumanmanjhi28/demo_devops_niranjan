#!/usr/bin/env pwsh
# AWS Resource Cleanup Script
# This script will destroy all demo-devops related resources to avoid costs

param(
    [Parameter(Mandatory=$true)]
    [string]$AWS_ACCESS_KEY_ID,
    
    [Parameter(Mandatory=$true)]
    [string]$AWS_SECRET_ACCESS_KEY,
    
    [switch]$DryRun = $false
)

$env:AWS_ACCESS_KEY_ID = $AWS_ACCESS_KEY_ID
$env:AWS_SECRET_ACCESS_KEY = $AWS_SECRET_ACCESS_KEY
$env:AWS_DEFAULT_REGION = "us-east-1"

Write-Host "======================================" -ForegroundColor Cyan
Write-Host "AWS Resource Cleanup Script" -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan

if ($DryRun) {
    Write-Host "`n🔍 DRY RUN MODE - No resources will be deleted" -ForegroundColor Yellow
} else {
    Write-Host "`n⚠️  LIVE MODE - Resources will be deleted!" -ForegroundColor Red
    Write-Host "Press Ctrl+C to cancel or wait 10 seconds to continue..." -ForegroundColor Yellow
    Start-Sleep -Seconds 10
}

function Remove-Resource {
    param([string]$Command, [string]$Description)
    
    if ($DryRun) {
        Write-Host "  [DRY RUN] Would execute: $Description" -ForegroundColor Yellow
    } else {
        Write-Host "  Deleting: $Description" -ForegroundColor Red
        Invoke-Expression $Command
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  ✓ Deleted successfully" -ForegroundColor Green
        } else {
            Write-Host "  ⚠ Failed to delete" -ForegroundColor Yellow
        }
    }
}

Write-Host "`n=== Phase 1: EKS Resources ===" -ForegroundColor Cyan

# 1. Delete EKS Node Groups
$clusters = aws eks list-clusters --output json | ConvertFrom-Json
foreach ($cluster in $clusters.clusters) {
    Write-Host "`nCluster: $cluster"
    $nodeGroups = aws eks list-nodegroups --cluster-name $cluster --output json | ConvertFrom-Json
    foreach ($ng in $nodeGroups.nodegroups) {
        Remove-Resource "aws eks delete-nodegroup --cluster-name $cluster --nodegroup-name $ng" "Node Group: $ng"
        if (-not $DryRun) { Start-Sleep -Seconds 30 }
    }
}

# 2. Wait for node groups to delete
if (-not $DryRun -and $nodeGroups) {
    Write-Host "`nWaiting for node groups to delete (this may take 5-10 minutes)..." -ForegroundColor Yellow
    Start-Sleep -Seconds 120
}

# 3. Delete EKS Clusters
foreach ($cluster in $clusters.clusters) {
    Remove-Resource "aws eks delete-cluster --name $cluster" "EKS Cluster: $cluster"
}

Write-Host "`n=== Phase 2: Load Balancers ===" -ForegroundColor Cyan

# 4. Delete Load Balancers
$lbs = aws elbv2 describe-load-balancers --output json 2>$null | ConvertFrom-Json
foreach ($lb in $lbs.LoadBalancers) {
    Remove-Resource "aws elbv2 delete-load-balancer --load-balancer-arn $($lb.LoadBalancerArn)" "Load Balancer: $($lb.LoadBalancerName)"
}

Write-Host "`n=== Phase 3: RDS ===" -ForegroundColor Cyan

# 5. Delete RDS Instances
$rdsInstances = aws rds describe-db-instances --output json 2>$null | ConvertFrom-Json
foreach ($db in $rdsInstances.DBInstances) {
    Remove-Resource "aws rds delete-db-instance --db-instance-identifier $($db.DBInstanceIdentifier) --skip-final-snapshot" "RDS: $($db.DBInstanceIdentifier)"
}

Write-Host "`n=== Phase 4: NAT Gateways & Elastic IPs ===" -ForegroundColor Cyan

# 6. Delete NAT Gateways
$natGateways = aws ec2 describe-nat-gateways --filter "Name=state,Values=available,pending" --output json | ConvertFrom-Json
foreach ($nat in $natGateways.NatGateways) {
    Remove-Resource "aws ec2 delete-nat-gateway --nat-gateway-id $($nat.NatGatewayId)" "NAT Gateway: $($nat.NatGatewayId)"
}

# Wait for NAT Gateways to delete
if (-not $DryRun -and $natGateways.NatGateways.Count -gt 0) {
    Write-Host "`nWaiting for NAT Gateways to delete (2 minutes)..." -ForegroundColor Yellow
    Start-Sleep -Seconds 120
}

# 7. Release Elastic IPs
$eips = aws ec2 describe-addresses --output json | ConvertFrom-Json
foreach ($eip in $eips.Addresses) {
    if ($eip.AllocationId) {
        Remove-Resource "aws ec2 release-address --allocation-id $($eip.AllocationId)" "Elastic IP: $($eip.PublicIp)"
    }
}

Write-Host "`n=== Phase 5: EC2 Instances ===" -ForegroundColor Cyan

# 8. Terminate EC2 Instances
$instances = aws ec2 describe-instances --filters "Name=instance-state-name,Values=running,stopped,stopping,pending" --query "Reservations[].Instances[].InstanceId" --output json | ConvertFrom-Json
if ($instances.Count -gt 0) {
    $instanceIds = $instances -join " "
    Remove-Resource "aws ec2 terminate-instances --instance-ids $instanceIds" "EC2 Instances: $($instances.Count)"
}

Write-Host "`n=== Phase 6: VPC Resources ===" -ForegroundColor Cyan

# 9. Delete VPCs and associated resources
$vpcs = aws ec2 describe-vpcs --filters "Name=isDefault,Values=false" --output json | ConvertFrom-Json
foreach ($vpc in $vpcs.Vpcs) {
    $vpcId = $vpc.VpcId
    Write-Host "`nVPC: $vpcId"
    
    # Delete subnets
    $subnets = aws ec2 describe-subnets --filters "Name=vpc-id,Values=$vpcId" --output json | ConvertFrom-Json
    foreach ($subnet in $subnets.Subnets) {
        Remove-Resource "aws ec2 delete-subnet --subnet-id $($subnet.SubnetId)" "Subnet: $($subnet.SubnetId)"
    }
    
    # Delete route tables
    $routeTables = aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$vpcId" --output json | ConvertFrom-Json
    foreach ($rt in $routeTables.RouteTables) {
        if (-not ($rt.Associations | Where-Object { $_.Main })) {
            Remove-Resource "aws ec2 delete-route-table --route-table-id $($rt.RouteTableId)" "Route Table: $($rt.RouteTableId)"
        }
    }
    
    # Delete internet gateways
    $igws = aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$vpcId" --output json | ConvertFrom-Json
    foreach ($igw in $igws.InternetGateways) {
        Remove-Resource "aws ec2 detach-internet-gateway --internet-gateway-id $($igw.InternetGatewayId) --vpc-id $vpcId" "Detach IGW: $($igw.InternetGatewayId)"
        Remove-Resource "aws ec2 delete-internet-gateway --internet-gateway-id $($igw.InternetGatewayId)" "IGW: $($igw.InternetGatewayId)"
    }
    
    # Delete security groups
    $sgs = aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpcId" --output json | ConvertFrom-Json
    foreach ($sg in $sgs.SecurityGroups) {
        if ($sg.GroupName -ne "default") {
            Remove-Resource "aws ec2 delete-security-group --group-id $($sg.GroupId)" "Security Group: $($sg.GroupName)"
        }
    }
    
    # Delete VPC
    Remove-Resource "aws ec2 delete-vpc --vpc-id $vpcId" "VPC: $vpcId"
}

Write-Host "`n=== Phase 7: Storage ===" -ForegroundColor Cyan

# 10. Delete EBS Volumes
$volumes = aws ec2 describe-volumes --filters "Name=status,Values=available" --output json | ConvertFrom-Json
foreach ($vol in $volumes.Volumes) {
    Remove-Resource "aws ec2 delete-volume --volume-id $($vol.VolumeId)" "EBS Volume: $($vol.VolumeId)"
}

# 11. Delete ECR Repositories
$repos = aws ecr describe-repositories --output json 2>$null | ConvertFrom-Json
foreach ($repo in $repos.repositories) {
    Remove-Resource "aws ecr delete-repository --repository-name $($repo.repositoryName) --force" "ECR Repo: $($repo.repositoryName)"
}

Write-Host "`n=== Phase 8: IAM Resources ===" -ForegroundColor Cyan

# 12. Delete IAM Users (GitHub Actions)
$users = aws iam list-users --output json | ConvertFrom-Json
foreach ($user in $users.Users) {
    if ($user.UserName -like '*demo-devops*' -or $user.UserName -like '*github-actions*') {
        # Delete access keys
        $keys = aws iam list-access-keys --user-name $user.UserName --output json | ConvertFrom-Json
        foreach ($key in $keys.AccessKeyMetadata) {
            Remove-Resource "aws iam delete-access-key --user-name $($user.UserName) --access-key-id $($key.AccessKeyId)" "Access Key: $($key.AccessKeyId)"
        }
        
        # Delete user policies
        $policies = aws iam list-user-policies --user-name $user.UserName --output json | ConvertFrom-Json
        foreach ($policy in $policies.PolicyNames) {
            Remove-Resource "aws iam delete-user-policy --user-name $($user.UserName) --policy-name $policy" "User Policy: $policy"
        }
        
        # Delete user
        Remove-Resource "aws iam delete-user --user-name $($user.UserName)" "IAM User: $($user.UserName)"
    }
}

Write-Host "`n=== Phase 9: Backend Resources ===" -ForegroundColor Cyan

# 13. Delete S3 Bucket (Terraform State)
$bucket = "demo-devops-terraform-state-284874841655"
$bucketExists = aws s3api head-bucket --bucket $bucket 2>&1
if ($LASTEXITCODE -eq 0) {
    Remove-Resource "aws s3 rb s3://$bucket --force" "S3 Bucket: $bucket"
}

# 14. Delete DynamoDB Table (Terraform Locks)
$table = "demo-devops-terraform-locks"
$tableExists = aws dynamodb describe-table --table-name $table 2>&1
if ($LASTEXITCODE -eq 0) {
    Remove-Resource "aws dynamodb delete-table --table-name $table" "DynamoDB Table: $table"
}

Write-Host "`n=== Phase 10: Logs ===" -ForegroundColor Cyan

# 15. Delete CloudWatch Log Groups
$logGroups = aws logs describe-log-groups --log-group-name-prefix "/aws/eks" --output json 2>$null | ConvertFrom-Json
foreach ($lg in $logGroups.logGroups) {
    Remove-Resource "aws logs delete-log-group --log-group-name $($lg.logGroupName)" "Log Group: $($lg.logGroupName)"
}

Write-Host "`n======================================" -ForegroundColor Cyan
Write-Host "Cleanup Complete!" -ForegroundColor Green
Write-Host "======================================" -ForegroundColor Cyan

if ($DryRun) {
    Write-Host "`nThis was a DRY RUN. Run without -DryRun to actually delete resources." -ForegroundColor Yellow
} else {
    Write-Host "`nAll resources have been deleted." -ForegroundColor Green
    Write-Host "Please verify in AWS Console that all resources are gone." -ForegroundColor Yellow
}
