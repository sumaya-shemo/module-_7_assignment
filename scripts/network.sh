#!/usr/bin/env bash
# 01-network.sh - VPC, 8 subnets, IGW, NAT, route tables, security groups, key pair
source "$(dirname "$0")/lib.sh"

[[ "$DB_PASS" == CHANGE_ME* ]] && { echo "Edit DB_PASS in config.env first"; exit 1; }
echo "Region: $AWS_DEFAULT_REGION | Your IP for SSH: $MY_IP"

# ---- key pair ----
if ! aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1; then
  aws ec2 create-key-pair --key-name "$KEY_NAME" --query KeyMaterial --output text > "$DIR/$KEY_NAME.pem"
  chmod 400 "$DIR/$KEY_NAME.pem"
  echo "Created key pair, saved to $DIR/$KEY_NAME.pem (keep it safe, never commit it)"
fi

# ---- VPC ----
save VPC_ID "$(aws ec2 create-vpc --cidr-block "$VPC_CIDR" --query Vpc.VpcId --output text)"
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames
tag "$VPC_ID" todo-vpc

# ---- subnets ----
mk_subnet() {  # VAR name cidr az
  local id
  id=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$3" --availability-zone "$4" \
        --query Subnet.SubnetId --output text)
  tag "$id" "$2"; save "$1" "$id"
}
mk_subnet PUB_A public-a      "$PUB_A_CIDR" "$AZ_A"
mk_subnet PUB_B public-b      "$PUB_B_CIDR" "$AZ_B"
mk_subnet WEB_A private-web-a "$WEB_A_CIDR" "$AZ_A"
mk_subnet WEB_B private-web-b "$WEB_B_CIDR" "$AZ_B"
mk_subnet APP_A private-app-a "$APP_A_CIDR" "$AZ_A"
mk_subnet APP_B private-app-b "$APP_B_CIDR" "$AZ_B"
mk_subnet DB_A  private-db-a  "$DB_A_CIDR"  "$AZ_A"
mk_subnet DB_B  private-db-b  "$DB_B_CIDR"  "$AZ_B"

# ---- Internet Gateway ----
save IGW_ID "$(aws ec2 create-internet-gateway --query InternetGateway.InternetGatewayId --output text)"
tag "$IGW_ID" todo-igw
aws ec2 attach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"

# ---- NAT Gateway (one NAT in public-a to save cost; see README note for one-per-AZ) ----
save NAT_EIP_ALLOC "$(aws ec2 allocate-address --domain vpc --query AllocationId --output text)"
save NAT_ID "$(aws ec2 create-nat-gateway --subnet-id "$PUB_A" --allocation-id "$NAT_EIP_ALLOC" \
                --query NatGateway.NatGatewayId --output text)"
tag "$NAT_ID" todo-nat
echo "Waiting for NAT Gateway (1-2 minutes)..."
aws ec2 wait nat-gateway-available --nat-gateway-ids "$NAT_ID"

# ---- route tables ----
mk_rt() { local id; id=$(aws ec2 create-route-table --vpc-id "$VPC_ID" --query RouteTable.RouteTableId --output text); tag "$id" "$2"; save "$1" "$id"; }
mk_rt PUB_RT  public-rt
mk_rt PRIV_RT private-rt
mk_rt DB_RT   db-rt          # local route only: the database has no internet path at all

aws ec2 create-route --route-table-id "$PUB_RT"  --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID"     >/dev/null
aws ec2 create-route --route-table-id "$PRIV_RT" --destination-cidr-block 0.0.0.0/0 --nat-gateway-id "$NAT_ID" >/dev/null

for s in "$PUB_A" "$PUB_B";                    do aws ec2 associate-route-table --route-table-id "$PUB_RT"  --subnet-id "$s" >/dev/null; done
for s in "$WEB_A" "$WEB_B" "$APP_A" "$APP_B";  do aws ec2 associate-route-table --route-table-id "$PRIV_RT" --subnet-id "$s" >/dev/null; done
for s in "$DB_A" "$DB_B";                      do aws ec2 associate-route-table --route-table-id "$DB_RT"   --subnet-id "$s" >/dev/null; done

# ---- security groups ----
mk_sg() {  # VAR name description
  local id
  id=$(aws ec2 create-security-group --group-name "$2" --description "$3" --vpc-id "$VPC_ID" \
        --query GroupId --output text)
  tag "$id" "$2"; save "$1" "$id"
}
allow_cidr() { aws ec2 authorize-security-group-ingress --group-id "$1" --protocol tcp --port "$2" --cidr "$3" >/dev/null; }
allow_sg()   { aws ec2 authorize-security-group-ingress --group-id "$1" --protocol tcp --port "$2" --source-group "$3" >/dev/null; }

mk_sg BASTION_SG  bastion-sg  "SSH from my IP"
mk_sg LB_SG       lb-sg       "Public HTTP/HTTPS to nginx load balancer"
mk_sg FRONTEND_SG frontend-sg "HTTP from load balancer"
mk_sg BACKEND_SG  backend-sg  "API port from frontend"
mk_sg RDS_SG      rds-sg      "MySQL from backend"

allow_cidr "$BASTION_SG" 22 "$MY_IP/32"

allow_cidr "$LB_SG" 80  0.0.0.0/0
allow_cidr "$LB_SG" 443 0.0.0.0/0
allow_sg   "$LB_SG" 22  "$BASTION_SG"

allow_sg "$FRONTEND_SG" 80 "$LB_SG"
allow_sg "$FRONTEND_SG" 22 "$BASTION_SG"

allow_sg "$BACKEND_SG" "$APP_PORT" "$FRONTEND_SG"
allow_sg "$BACKEND_SG" 22          "$BASTION_SG"

allow_sg "$RDS_SG" 3306 "$BACKEND_SG"

echo "Network ready. IDs saved in $IDS"
