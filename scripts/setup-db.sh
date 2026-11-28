#!/usr/bin/env bash
# 02-rds.sh - DB subnet group + private RDS MySQL (single instance, not publicly accessible)
source "$(dirname "$0")/lib.sh"

aws rds create-db-subnet-group \
  --db-subnet-group-name todo-db-subnet-group \
  --db-subnet-group-description "Private DB subnets for To-Do app" \
  --subnet-ids "$DB_A" "$DB_B" >/dev/null
save DB_SUBNET_GROUP todo-db-subnet-group

aws rds create-db-instance \
  --db-instance-identifier todo-db \
  --engine mysql \
  --db-instance-class db.t3.micro \
  --allocated-storage 20 --storage-type gp3 --storage-encrypted \
  --master-username "$DB_USER" --master-user-password "$DB_PASS" \
  --db-name "$DB_NAME" \
  --db-subnet-group-name todo-db-subnet-group \
  --vpc-security-group-ids "$RDS_SG" \
  --no-publicly-accessible --no-multi-az \
  --backup-retention-period 1 \
  --no-deletion-protection >/dev/null
save RDS_ID todo-db

echo "Waiting for RDS to become available (5-10 minutes)..."
aws rds wait db-instance-available --db-instance-identifier todo-db
save DB_HOST "$(aws rds describe-db-instances --db-instance-identifier todo-db \
                 --query 'DBInstances[0].Endpoint.Address' --output text)"
echo "RDS endpoint: $DB_HOST"
