#!/usr/bin/env pwsh
# Multi-Region AWS Cleanup Script
# Cleans up resources across all AWS regions

param(
    [Parameter(Mandatory=$true)]
    [string]$AWS_ACCESS_KEY_ID,
    
    [Parameter(Mandatory=$true)]
    [string]$AWS_SECRET_ACCESS_KEY
)

$env:AWS_ACCESS_KEY_ID = $AWS_ACCESS_KEY_ID
$env:AWS_SECRET_ACCESS_KEY = $AWS_SECRET_ACCESS_KEY

Write-Host "======================================" -ForegroundColor Cyan
Write-Host "  MULTI-REGION AWS CLEANUP" -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan

# All AWS regions
$regions = @(
    "us-east-1", "us-east-2", "us-west-1", "us-west-2",
    "ap-south-1", "ap-northeast-1", "ap-northeast-2", "ap-southeast-1", "ap-southeast-2",
    "ca-central-1",
    "eu-central-1", "eu-west-1", "eu-west-2", "eu-west-3", "eu-north-1",
    "sa-east-1"
)

$totalDeleted = 0

foreach ($region in $regions) {
    Write-Host "`n=== REGION: $region ===" -ForegroundColor Yellow
    
    # ECR Repositories
    Write-Host "  Checking ECR repositories..."
    $repos = aws ecr describe-repositories --region $region --query 'repositories[*].repositoryName' --output text 2>$null
    
    if ($repos -and $repos.Trim()) {
        $repoList = $repos.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        Write-Host "    Found $($repoList.Count) repository/repositories" -ForegroundColor Yellow
        
        foreach ($repo in $repoList) {
            Write-Host "      Deleting: $repo" -ForegroundColor Red
            aws ecr delete-repository --repository-name $repo --region $region --force 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "      ✓ Deleted" -ForegroundColor Green
                $totalDeleted++
            }
        }
    } else {
        Write-Host "    ✓ No ECR repositories" -ForegroundColor Green
    }
    
    # CloudWatch Log Groups
    Write-Host "  Checking CloudWatch Log Groups..."
    $logGroups = aws logs describe-log-groups --region $region --query 'logGroups[*].logGroupName' --output text 2>$null
    
    if ($logGroups -and $logGroups.Trim()) {
        $logList = $logGroups.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        Write-Host "    Found $($logList.Count) log group(s)" -ForegroundColor Yellow
        
        foreach ($logGroup in $logList) {
            Write-Host "      Deleting: $logGroup" -ForegroundColor Red
            aws logs delete-log-group --log-group-name $logGroup --region $region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "      ✓ Deleted" -ForegroundColor Green
                $totalDeleted++
            }
        }
    } else {
        Write-Host "    ✓ No log groups" -ForegroundColor Green
    }
    
    # NAT Gateways
    Write-Host "  Checking NAT Gateways..."
    $natGateways = aws ec2 describe-nat-gateways --region $region --filter "Name=state,Values=available" --query 'NatGateways[*].NatGatewayId' --output text 2>$null
    
    if ($natGateways -and $natGateways.Trim()) {
        $natList = $natGateways.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        Write-Host "    Found $($natList.Count) NAT Gateway(s)" -ForegroundColor Yellow
        
        foreach ($nat in $natList) {
            Write-Host "      Deleting: $nat" -ForegroundColor Red
            aws ec2 delete-nat-gateway --nat-gateway-id $nat --region $region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "      ✓ Deleted" -ForegroundColor Green
                $totalDeleted++
            }
        }
    } else {
        Write-Host "    ✓ No NAT Gateways" -ForegroundColor Green
    }
    
    # Elastic IPs
    Write-Host "  Checking Elastic IPs..."
    $eips = aws ec2 describe-addresses --region $region --query 'Addresses[*].AllocationId' --output text 2>$null
    
    if ($eips -and $eips.Trim()) {
        $eipList = $eips.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        Write-Host "    Found $($eipList.Count) Elastic IP(s)" -ForegroundColor Yellow
        
        foreach ($eip in $eipList) {
            Write-Host "      Releasing: $eip" -ForegroundColor Red
            aws ec2 release-address --allocation-id $eip --region $region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "      ✓ Released" -ForegroundColor Green
                $totalDeleted++
            }
        }
    } else {
        Write-Host "    ✓ No Elastic IPs" -ForegroundColor Green
    }
    
    # Load Balancers
    Write-Host "  Checking Load Balancers..."
    $lbs = aws elbv2 describe-load-balancers --region $region --query 'LoadBalancers[*].LoadBalancerArn' --output text 2>$null
    
    if ($lbs -and $lbs.Trim()) {
        $lbList = $lbs.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        Write-Host "    Found $($lbList.Count) Load Balancer(s)" -ForegroundColor Yellow
        
        foreach ($lb in $lbList) {
            Write-Host "      Deleting: $lb" -ForegroundColor Red
            aws elbv2 delete-load-balancer --load-balancer-arn $lb --region $region 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "      ✓ Deleted" -ForegroundColor Green
                $totalDeleted++
            }
        }
    } else {
        Write-Host "    ✓ No Load Balancers" -ForegroundColor Green
    }
}

# S3 Buckets (global service)
Write-Host "`n=== S3 BUCKETS (Global) ===" -ForegroundColor Yellow
$buckets = aws s3api list-buckets --query 'Buckets[*].Name' --output text 2>$null

if ($buckets -and $buckets.Trim()) {
    $bucketList = $buckets.Split("`t") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    Write-Host "  Found $($bucketList.Count) bucket(s)" -ForegroundColor Yellow
    
    foreach ($bucket in $bucketList) {
        Write-Host "    Deleting: $bucket" -ForegroundColor Red
        # Empty bucket first
        aws s3 rm "s3://$bucket" --recursive 2>$null
        # Delete bucket
        aws s3 rb "s3://$bucket" --force 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "    ✓ Deleted" -ForegroundColor Green
            $totalDeleted++
        } else {
            Write-Host "    ⚠ Failed (may have versioning)" -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "  ✓ No S3 buckets" -ForegroundColor Green
}

Write-Host "`n======================================" -ForegroundColor Cyan
Write-Host "  CLEANUP COMPLETE" -ForegroundColor Cyan
Write-Host "  Total resources deleted: $totalDeleted" -ForegroundColor Green
Write-Host "======================================" -ForegroundColor Cyan
