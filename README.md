# Part A: Basic AWS 3-Tier VPC Architecture

## What an AWS VPC

An AWS VPC (Virtual Private Cloud) is my own logically isolated virtual
network inside AWS. Think of it as a private data center in the cloud,
where I can decide the IP address range, how the network is divided up,
and what can talk to what.

Core building blocks of VPC:

  * CIDR block

  * Subnets
 
  * Route tables

  * Internet Gateway (IGW)

  * NAT Gateway

  * Security groups

  * Network ACLs

## Why a Custom VPC is needed for three-tier application, **explain below:**

A default VPC will technically run a three-tier app, but it\'s built for
quick experiments, not for separating tiers. A custom VPC is needed
because the three-tier design depends on network controls the default
VPC doesn\'t give that. A custom VPC is how turn \"three tiers\" from a
code structure into three actually separated, protected network layers.

#### Think of it like a building:

The default VPC is an open-plan room where everything sits together and
has an easy path to the outside. A three-tier app needs separate rooms
with locked doors: a lobby for visitors (web tier), an office behind it
(app tier), and a vault at the back (database tier). A custom VPC build
those rooms.

In Part A, I created a custom VPC named todo-vpc with CIDR block
10.0.0.0/16, because I wanted complete control over my application\'s
network. I separated frontend, backend and database resources into
different subnets to manage internet access and improve security.

#### CIDR block 10.0.0.0/16 for why:

10.0.0.0/16 is a popular default for a VPC or virtual network for a few
practical reasons. It's a private address range. These addresses aren\'t
routable on the public internet, so it can\'t clash with a real public
IP.

The /16 size is a good middle ground. CIDR prefix /16 gives 65,536
addresses (2\^16). It gives us large enough to split into many subnets
(for example, 256 subnets of /24, each with 256 addresses) across
multiple availability zones and tiers (public, private, database). It\'s
easy to read and subnetting.

## Public vs. private subnets, and where each tier went

A subnet is a slice of the VPC\'s IP range that lives in one
Availability Zone. What makes it \"public\" or \"private\" is its route
table, not its name. A public subnet has a route sending 0.0.0.0/0 to
the Internet Gateway, so resources there can be reached from the
internet if they have a public IP. A private subnet has no route to the
Internet Gateway, so nothing on the internet can start a connection to
it. Resources in a private subnet can still make outbound requests
through a NAT Gateway.

### How I decided where each tier goes 
I asked one question per tier: does this component need to be reached directly by users on the internet?

-   **Frontend → public subnet.** This is the only tier users need to
    reach. In the basic setup, the browser connects to it directly over
    HTTP/HTTPS, so it needs a public IP and a route to the Internet
    Gateway.

-   **Backend → private subnet.** The API only needs to talk to the
    frontend and the database. Users never call it directly, so exposing
    it would add risk for no benefit. Its security group only accepts
    traffic from the frontend\'s security group.

-   **Database → private subnet.** The database holds the data, so it is
    the most sensitive tier. It sits in the most restricted subnet, with
    public access turned off, and accepts connections only from the
    backend's security group. So I created a second private subnet for
    it.

## Explanation: For Module 4, the frontend was deployed in the public subnet

The VPC CIDR (10.0.0.0/16) is the entire private address pool: 65,536
IPs, from 10.0.0.0 to 10.0.255.255.

A subnet is a smaller slice of that pool, and it must fall inside the
VPC range. 10.0.1.0/24 is one slice of 256 addresses (AWS reserves 5, so
251 are usable).A /24 is a convention, not a rule. It keeps the
numbering readable: the third octet identifies the subnet.

"Public" has nothing to do with the IP range. A subnet is public only
because its route table has a route like 0.0.0.0/0 → Internet Gateway.

I deployed the frontend EC2 instance in the public subnet (10.0.1.0/24).
The frontend uses Ubuntu and Nginx to serve the Todo application.

The public subnet is connected to the Internet Gateway through its route
table. The frontend EC2 instance has a public IPv4 address so users can
access the website.

## Explanation: For Module 4 backend was deployed in the private subnet

The backend shouldn\'t be reachable from the internet. In a private
subnet it has no public IP and no direct inbound route, so only the
web/load balancer tier can talk to it. That shrinks the attack surface
and keeps app logic and database path protected. For outbound access
(external APIs), it goes through a NAT gateway

I deployed the backend EC2 instance in the private application subnet
(10.0.2.0/24).

The backend runs Node.js and Express and processes API requests from the
frontend. It does not have a public IP address.

The backend Security Group allows TCP port 3000 only from the frontend
Security Group.

## Explanation: The database (AWS RDS) was deployed in the private subnet

The RDS instance is launched into a **DB subnet group** made up of
private subnets, which have no route to an internet gateway. Public
accessibility is set to **No**, so it gets no public IP, and its
security group allows inbound MySQL (3306) only from the app tier\'s
security group, not from 0.0.0.0/0. The web tier reaches the API, and
the API alone reaches the database, so traffic flows web → app → DB.

I deployed Amazon RDS with MySQL in private database subnets
(10.0.3.0/24).

The database is not publicly accessible. Its Security Group allows MySQL
traffic on port 3306 only from the backend Security Group.

This prevents direct internet access to sensitive application data.

## Explanation: NAT Gateway

A NAT Gateway lets resources in a private subnet reach the internet
**outbound** without being reachable from the internet **inbound**.

**Why it's needed:** Private subnet instances have no public
IP and no route to an Internet Gateway, so they can\'t talk to the
internet at all. The NAT Gateway sits in a public subnet, and the
private subnet\'s route table sends internet-bound traffic (0.0.0.0/0)
to it. It translates the private IP to its own Elastic IP on the way out
and routes responses back.

**What it lets private resources do:**

 -- Download OS patches and package updates

 -- Call external APIs and third-party services

 -- Pull container images or code from public repos

**What it doesn't allow:** the internet can't initiate
connections to those resources, which keeps app and database tiers
protected.

I created a NAT Gateway in the public subnet. It allows private EC2
instances to initiate outbound internet connections without exposing
them directly to incoming internet connections.

## Explanation: Security Groups

I gave each tier its own security group and made each one reference the
group in front of it instead of using IP ranges. That way a tier only
accepts traffic from the tier directly above it, and nothing can skip a
layer.

**Frontend (web tier): todo-web-sg**

This is the only tier that faces the internet.

**Frontend (web tier): todo-web-sg**

This is the only tier that faces the internet.

| **Direction** | **Port** | **Protocol** | **Source / Destination** | **Purpose** |
|:--------------|:--------:|:------------:|:------------------------:|:-----------|
| Inbound | 80 | HTTP | `0.0.0.0/0` | Allow public HTTP web traffic |
| Inbound | 443 | HTTPS | `0.0.0.0/0` | Allow secure HTTPS traffic (when TLS is configured) |
| Inbound | 22 | SSH | `My IP/32` | Allow SSH administration from your IP address only |
| Outbound | All | All | `0.0.0.0/0` | Allow outbound connections for API access, package installation, and system updates |

**Backend (app tier): todo-app-sg**

The Node.js API lives here. It can\'t be reached from the internet at
all.

| Direction | Port | Source / Destination | Purpose |
|-----------|------|----------------------|---------|
| Inbound | 3000 (API) | `todo-web-sg` | Allow API access only from the web tier. |
| Inbound | 22 (SSH) | `todo-web-sg` | Allow administrative SSH access through the web tier. |
| Outbound | 3306 (MySQL) | `todo-db-sg` | Allow communication with the database tier. |
| Outbound | 443 (HTTPS) | `0.0.0.0/0` | Allow secure outbound internet access for package installations through the NAT Gateway. |

**Database tier: todo-db-sg**

MySQL is the most locked-down tier.
| Direction | Port | Source / Destination | Purpose |
|-----------|------|----------------------|---------|
| Inbound | 3306 (MySQL) | `todo-app-sg` | Allows only the Todo App API security group to connect to the database. |
| Outbound | None required | N/A | The database does not initiate outbound connections. |

**Why it's set up this way**

Anyone on the internet can only reach the frontend. A compromised web
server can talk to the API but can\'t touch the database directly. The
database only trusts the one security group that actually needs it. And
because the rules point at security groups rather than IPs, they keep
working when instances are replaced or their private IPs change.

## AWS Basic 3-Tier Architecture
```mermaid
flowchart TB
     subgraph AWS["AWS CLOUD"]
        subgraph VPC["VPC: todo-vpc | 10.0.0.0/16"]

            IGW["Internet Gateway (IGW)"]

            subgraph PUBLIC["Public Subnet | 10.0.1.0/24"]
                PUB_RT["Public Route Table<br/>10.0.0.0/16 → Local<br/>0.0.0.0/0 → IGW"]
                FRONT_SG["Frontend Security Group<br/>HTTP 80 / HTTPS 443"]
                FRONT["Frontend EC2<br/>Ubuntu + Nginx<br/>React Application"]
                NAT["NAT Gateway<br/>Elastic IP"]
            end

            subgraph PRIVATE_APP["Private Application Subnet | 10.0.2.0/24"]
                APP_RT["Private Route Table<br/>10.0.0.0/16 → Local<br/>0.0.0.0/0 → NAT"]
                BACK_SG["Backend Security Group<br/>Allow TCP 3000<br/>Source: Frontend SG"]
                BACK["Backend EC2<br/>Node.js + Express<br/>API Port 3000"]
            end

            subgraph PRIVATE_DB["Private Database Subnet | 10.0.3.0/24"]
                DB_RT["Database Route Table<br/>10.0.0.0/16 → Local"]
                DB_SG["Database Security Group<br/>Allow TCP 3306<br/>Source: Backend SG"]
                RDS[("AWS RDS<br/>MySQL Database<br/>Port 3306")]
            end
        end
    end

    INTERNET <-->|"HTTP / HTTPS"| IGW
    IGW <-->|"Internet traffic"| FRONT
    PUB_RT -.-> FRONT
    FRONT_SG -.-> FRONT

    FRONT -->|"API Request :3000"| BACK
    APP_RT -.-> BACK
    BACK_SG -.-> BACK

    BACK -->|"SQL Query :3306"| RDS
    DB_RT -.-> RDS
    DB_SG -.-> RDS

    BACK -.->|"Outbound internet requests"| NAT
    NAT -->|"Public subnet route"| IGW

    classDef public fill:#dbeafe,stroke:#2563eb,color:#1e3a8a
    classDef private fill:#dcfce7,stroke:#16a34a,color:#14532d
    classDef database fill:#f3e8ff,stroke:#9333ea,color:#581c87
    classDef network fill:#fef3c7,stroke:#d97706,color:#78350f

    class FRONT,FRONT_SG public
    class BACK,BACK_SG private
    class RDS,DB_SG database
    class IGW,NAT,PUB_RT,APP_RT,DB_RT network
```

_______________________________________________________________________________________________________________
# Part B: Production-Ready, Fully Private 3-Tier To-Do App (Express.js)

## 1. Architecture at a glance

Instead of a managed ALB/NLB, this setup uses a self-managed **nginx reverse proxy as the load balancer** and a **bastion host** for administration. Only those two machines live in public subnets. Every application and data component is in a private subnet with no public IP.

| Layer | Component | Subnet (AZ-a / AZ-b) | Public IP? |
|---|---|---|---|
| Entry point | nginx load balancer (`lb-nginx`) | Public `10.0.1.0/24` / `10.0.2.0/24` | Yes (Elastic IP) |
| Admin access | Bastion host | Public `10.0.1.0/24` | Yes (Elastic IP) |
| Outbound only | NAT Gateway | Public `10.0.1.0/24` | Yes (EIP) |
| Tier 1 | Frontend: nginx serving HTML/JS (`web-1`, `web-2`) | Private-web `10.0.11.0/24` / `10.0.12.0/24` | No |
| Tier 2 | Backend: Express.js API (`api-1`, `api-2`) | Private-app `10.0.21.0/24` / `10.0.22.0/24` | No |
| Tier 3 | Database: RDS MySQL | Private-db `10.0.31.0/24` / `10.0.32.0/24` | No |

VPC CIDR: `10.0.0.0/16`, two Availability Zones.

**Traffic flow**

```
User ──HTTP 80──► lb-nginx (public, EIP)
                     │  round-robin upstream
                     ▼
              web-1 / web-2 (private, nginx: static files + /api proxy)
                     │  /api/* → upstream
                     ▼
              api-1 / api-2 (private, Express on :3000)
                     │  MySQL :3306
                     ▼
                RDS MySQL (private, no public access)

Admin ──SSH 22 (My IP only)──► Bastion ──SSH 22──► any private instance
Private instances ──outbound only──► NAT Gateway ──► Internet Gateway
```
**Architecture diagram**
```mermaid
flowchart TB
    user(["User / Browser"])
    admin(["Admin laptop"])
    igw["Internet Gateway"]

    user -->|"HTTP 80 / HTTPS 443"| igw
    admin -->|"SSH 22 from my IP only"| igw

    subgraph VPC["VPC 10.0.0.0/16"]

        subgraph PUB["Public subnets - route table: 0.0.0.0/0 to IGW"]
            direction LR
            bastion["Bastion Host<br/>public-a 10.0.1.0/24<br/>bastion-sg"]
            nginxlb["nginx Load Balancer<br/>public-b 10.0.2.0/24<br/>lb-sg"]
            nat["NAT Gateway<br/>Elastic IP"]
        end

        subgraph WEB["Private web subnets - route: 0.0.0.0/0 to NAT"]
            direction LR
            fe1["Frontend A - nginx + HTML<br/>10.0.11.0/24<br/>frontend-sg"]
            fe2["Frontend B - nginx + HTML<br/>10.0.12.0/24<br/>frontend-sg"]
        end

        subgraph APP["Private app subnets - route: 0.0.0.0/0 to NAT"]
            direction LR
            be1["Backend A - Express.js<br/>10.0.21.0/24 port 3000<br/>backend-sg"]
            be2["Backend B - Express.js<br/>10.0.22.0/24 port 3000<br/>backend-sg"]
        end

        subgraph DB["Private DB subnets - local route only"]
            direction LR
            rds[("RDS MySQL<br/>10.0.31.0/24 and 10.0.32.0/24<br/>rds-sg port 3306")]
        end
    end

    igw --> nginxlb
    igw --> bastion

    nginxlb -->|"80"| fe1
    nginxlb -->|"80"| fe2
    fe1 -->|"/api/ to 3000"| be1
    fe1 -->|"/api/ to 3000"| be2
    fe2 -->|"/api/ to 3000"| be1
    fe2 -->|"/api/ to 3000"| be2
    be1 -->|"3306"| rds
    be2 -->|"3306"| rds

    bastion -.->|"SSH 22"| nginxlb
    bastion -.->|"SSH 22"| fe1
    bastion -.->|"SSH 22"| fe2
    bastion -.->|"SSH 22"| be1
    bastion -.->|"SSH 22"| be2

    fe1 -.->|"outbound updates"| nat
    fe2 -.->|"outbound updates"| nat
    be1 -.->|"outbound updates"| nat
    be2 -.->|"outbound updates"| nat
    nat -.-> igw

```

---

## 2. Why move the frontend into a private subnet

In the basic setup the frontend had a public IP and the internet talked to it directly. Moving it private fixes several problems:

- **Smaller attack surface:** the web servers can no longer be scanned or attacked directly. The only internet-facing HTTP endpoint is the load balancer.
- **One controlled door:** TLS, rate limiting, request size limits and logging can all be enforced in one place.
- **Scaling and failover:** web servers can be added, removed or replaced behind the balancer without changing anything users see.
- **No direct SSH exposure:** admin access is funneled through one hardened bastion.

## 3. What a load balancer is, and ALB vs NLB (and where nginx fits)

A load balancer accepts client traffic and spreads it over several healthy backend servers, stopping traffic to ones that fail.

| | ALB | NLB | nginx (this project) |
|---|---|---|---|
| OSI layer | 7 (HTTP/HTTPS) | 4 (TCP/UDP/TLS) | 7 (and 4 via `stream`) |
| Routing | By path, host, header | By port/protocol only | By `location` / `server_name` |
| Speed | Fast | Extremely fast, static IP, millions of req/s | Good for small/medium load |
| Managed? | Yes, multi-AZ | Yes, multi-AZ | **No, you run and patch it** |
| Health checks | Built in | Built in | Passive (`max_fails`); active needs nginx Plus |

I chose nginx because it behaves like an ALB for this app (HTTP-aware, path routing, headers), it teaches the mechanics of load balancing, and it is cheaper. The trade-off is that I own the availability of the balancer itself (see section 10).

---

## 4. Network build

### 4.1 VPC, subnets, gateways

1. Create VPC `todo-vpc` (`10.0.0.0/16`).

![VPC](docs/Screenshot/vpc.png)

2. Create 8 subnets (names and CIDRs in the table above): 2 public, 2 private-web, 2 private-app, 2 private-db. 

![Subnet](docs/Screenshot/subnet.png)

3. Create an Internet Gateway and attach it to the VPC.
4. Allocate an Elastic IP and create a NAT Gateway in the **public** subnet of AZ-a. 

![Nat-gateway](docs/Screenshot/todo-nat.png)



### 4.2 Route tables 

| Route table | Associated subnets | Routes |
|---|---|---|
| `rt-public` | both public | `10.0.0.0/16 → local`, `0.0.0.0/0 → IGW` |
| `rt-private-app` | private-web, private-app | `10.0.0.0/16 → local`, `0.0.0.0/0 → NAT` |
| `rt-private-db` | private-db | `10.0.0.0/16 → local` only (no internet route at all) |

The NAT is only for outbound package installs and updates. Nothing on the internet can start a connection to a private host.

![Route Tables](docs/Screenshot/route-table.png)


### 4.3 Security groups 

Each rule references another security group instead of an IP range, so only the intended tier can talk to the next one.

| SG | Inbound | Source |
|---|---|---|
| `sg-bastion` | TCP 22 | **My IP /32** only |
| `sg-lb` | TCP 80 (and 443 if using TLS) | `0.0.0.0/0` |
| `sg-lb` | TCP 22 | `sg-bastion` |
| `sg-web` | TCP 80 | `sg-lb` |
| `sg-web` | TCP 22 | `sg-bastion` |
| `sg-api` | TCP 3000 | `sg-web` |
| `sg-api` | TCP 22 | `sg-bastion` |
| `sg-db` | TCP 3306 | `sg-api` **only** |

Outbound can stay default (allow all) for app tiers, since they only reach the internet through NAT. `sg-db` needs no outbound internet.

![Security groups](docs/Screenshot/security_group.png)

-----------------

## 5. Database tier: RDS MySQL 

1. Create a **DB subnet group** `todo-db-subnets` with the two private-db subnets (RDS requires two AZs).
2. Create RDS MySQL (free-tier/`db.t3.micro` is fine): **Public access = No**, VPC `todo-vpc`, security group `sg-db`, initial database `tododb`.
3. Note the endpoint.

Seed the database from a **backend** server (it is the only host allowed to reach port 3306):

```bash
sudo dnf install -y mariadb105
mysql -h <RDS_ENDPOINT> -u admin -p tododb < schema.sql
```

`schema.sql`

```sql
CREATE TABLE IF NOT EXISTS tasks (
  id INT AUTO_INCREMENT PRIMARY KEY,
  title VARCHAR(255) NOT NULL,
  is_done TINYINT(1) NOT NULL DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO tasks (title, is_done) VALUES
  ('Create the VPC and subnets', 1),
  ('Deploy the Express API', 0),
  ('Test the load balancer', 0);
```
![RDS MySQL](docs/Screenshot/rds.png)

-------------------------

## 6. Bastion host: reaching private servers

Launch `bastion` (t3.micro, Amazon Linux 2023) in a public subnet with an Elastic IP and `sg-bastion`. Private instances are launched **without** a public IP, using the same key pair.

On my laptop, `~/.ssh/config`:

```
Host bastion
    HostName <BASTION_EIP>
    User ec2-user
    IdentityFile ~/.ssh/todo-key.pem

Host web-1
    HostName 10.0.11.10
    User ec2-user
    IdentityFile ~/.ssh/todo-key.pem
    ProxyJump bastion
# repeat for web-2, api-1, api-2, lb-nginx (private IP)
```

---

## 7. Backend tier: Express.js API (`api-1`, `api-2`)

Launch in private-app subnets with `sg-api`. Install Node and the code (via NAT):

```bash
sudo dnf install -y nodejs git
sudo mkdir -p /opt/todo-api && sudo chown ec2-user /opt/todo-api
cd /opt/todo-api && npm init -y && npm i express mysql2 cors
```

`/opt/todo-api/server.js`

```js
const express = require('express');
const mysql = require('mysql2/promise');

const app = express();
app.use(express.json());

const pool = mysql.createPool({
  host: process.env.DB_HOST,
  user: process.env.DB_USER,
  password: process.env.DB_PASSWORD,
  database: process.env.DB_NAME || 'tododb',
  connectionLimit: 10,
});

// Health check (used by me and by the web tier tests)
app.get('/api/health', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ok', host: require('os').hostname() });
  } catch (e) {
    res.status(500).json({ status: 'db-error' });
  }
});

app.get('/api/tasks', async (_req, res) => {
  const [rows] = await pool.query('SELECT * FROM tasks ORDER BY id DESC');
  res.json(rows);
});

app.post('/api/tasks', async (req, res) => {
  const title = (req.body.title || '').trim();
  if (!title) return res.status(400).json({ error: 'title required' });
  const [r] = await pool.query('INSERT INTO tasks (title) VALUES (?)', [title]);
  res.status(201).json({ id: r.insertId, title, is_done: 0 });
});

app.put('/api/tasks/:id', async (req, res) => {
  await pool.query('UPDATE tasks SET is_done = ? WHERE id = ?', [req.body.is_done ? 1 : 0, req.params.id]);
  res.json({ ok: true });
});

app.delete('/api/tasks/:id', async (req, res) => {
  await pool.query('DELETE FROM tasks WHERE id = ?', [req.params.id]);
  res.status(204).end();
});

app.listen(3000, '0.0.0.0', () => console.log('API listening on 3000'));
```

Secrets go in an env file, not in code: `/etc/todo-api.env` (`chmod 600`, owned by root)

```
DB_HOST=<RDS_ENDPOINT>
DB_USER=admin
DB_PASSWORD=<your-password>
DB_NAME=tododb
```

`/etc/systemd/system/todo-api.service`

```ini
[Unit]
Description=Todo Express API
After=network.target

[Service]
User=ec2-user
WorkingDirectory=/opt/todo-api
EnvironmentFile=/etc/todo-api.env
ExecStart=/usr/bin/node server.js
Restart=always

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload && sudo systemctl enable --now todo-api
curl localhost:3000/api/health
```

---

## 8. Frontend tier: nginx static site (`web-1`, `web-2`)

Launch in private-web subnets with `sg-web`.

```bash
sudo dnf install -y nginx
sudo systemctl enable --now nginx
```

Put the To-Do `index.html` in `/usr/share/nginx/html/`. The page should call the API using **relative URLs** (`fetch('/api/tasks')`) so it works no matter which public address users reach it through.

`/etc/nginx/conf.d/todo-web.conf`

```nginx
upstream api_tier {
    server 10.0.21.10:3000 max_fails=3 fail_timeout=10s;
    server 10.0.22.10:3000 max_fails=3 fail_timeout=10s;
}

server {
    listen 80 default_server;
    root /usr/share/nginx/html;
    index index.html;

    location / {
        try_files $uri $uri/ =404;
    }

    location /api/ {
        proxy_pass http://api_tier;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_next_upstream error timeout http_502 http_503;
    }
}
```

```bash
sudo nginx -t && sudo systemctl reload nginx
```

(If the default `server` block in `/etc/nginx/nginx.conf` conflicts, remove it.) Repeat on `web-2`.

---

## 9. nginx load balancer (public entry point)

Launch `lb-nginx` in a public subnet with an Elastic IP and `sg-lb`, then `sudo dnf install -y nginx`.

`/etc/nginx/conf.d/lb.conf`

```nginx
upstream web_tier {
    # round-robin by default; switch to "least_conn;" if requests vary a lot
    server 10.0.11.10:80 max_fails=3 fail_timeout=10s;
    server 10.0.12.10:80 max_fails=3 fail_timeout=10s;
}

server {
    listen 80 default_server;
    server_tokens off;
    client_max_body_size 1m;

    location /lb-health {
        access_log off;
        return 200 "lb ok\n";
    }

    location / {
        proxy_pass http://web_tier;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_next_upstream error timeout http_502 http_503 http_504;
        proxy_connect_timeout 3s;
    }
}
```

```bash
sudo nginx -t && sudo systemctl enable --now nginx
```
---

## 10. Exposing the app and testing end to end

Browse to `http://10.0.11.241`. 

Test each hop, working outward from the database:

| # | Hop | Command (where) | Expected |
|---|---|---|---|
| 1 | API → DB | `curl localhost:3000/api/health` (on api-1) | `{"status":"ok",...}` |
| 2 | Web → API | `curl localhost/api/tasks` (on web-1) | JSON list including seed rows |
| 3 | LB → Web | `curl localhost/` (on lb-nginx) | HTML of the To-Do page |
| 4 | User → LB | `curl -i http://<LB_EIP>/lb-health` (laptop) | `200 lb ok` |
| 5 | Full path | Add, tick and delete a task in the browser | Changes persist after refresh |
| 6 | Persistence | `SELECT * FROM tasks;` from api-1 | Your new task is in the table |

**Proof the balancing and failover work**

- Call `curl http://10.0.21.60/api/health` repeatedly: the `host` field alternates between `api-1` and `api-2`.
- Run `sudo systemctl stop nginx` on `web-1`: the site still loads through `web-2`. Start it again afterward.
- Run `sudo systemctl stop todo-api` on `api-1`: the app keeps working through `api-2`.

**Proof of isolation (negative tests)**

- `curl http://10.0.11.10` or `ssh` to any private IP from your laptop: times out (no public path).
- `mysql -h <RDS_ENDPOINT>` from your laptop: times out.
- `ssh` to the bastion from a different network/IP: blocked by `sg-bastion`.



---

## 11. Network security best practices applied

- **Least exposure:** only `lb-nginx` (80/443) and the bastion (22) are internet-reachable; everything else has no public IP.
- **Tier isolation with security-group references:** web ← LB, API ← web, DB ← API. A compromised web server still cannot talk to the database directly.
- **Bastion locked to my IP** and used as the only SSH path; SSH keys only, password login disabled.
- **Database never public:** `PubliclyAccessible = No`, dedicated private subnets, and a route table with no internet route.
- **NAT for outbound only:** private hosts can patch and install packages, but cannot be reached from outside.
- **Secrets out of code:** DB credentials in a root-only environment file (production upgrade: AWS Secrets Manager / SSM Parameter Store).
- **Hardening of nginx:** `server_tokens off`, `client_max_body_size`, timeouts, forwarded-header handling.
- **Multi-AZ layout** for every tier, so a single AZ failure does not take the app down.
- **Recommended next steps:** HTTPS with an ACM/Let's Encrypt certificate, VPC Flow Logs, CloudWatch alarms, `fail2ban` on the bastion, encrypted EBS and RDS storage, IMDSv2 required on all instances.

____________________________________________________________________________________________________________________________________________________________________________________________________

# Part C: Comparison and Reflection

## C1. Basic (Class 1) vs production-ready (Class 2)

| | Basic | Production-ready |
|---|---|---|
| **Security** | Frontend instance is directly exposed to the internet; backend and DB are protected. | Only the load balancer and bastion are exposed. Frontend, backend and DB are all private. Much smaller attack surface. |
| **Scalability** | Scaling means launching more public instances and managing their addresses by hand. | Add more instances behind the load balancer (and later an Auto Scaling group); clients still use one address. |
| **Availability** | One frontend means one point of failure. Everything in a single AZ. | Load balancer health checks route around failed instances; resources spread across 2 AZs. |
| **Cost** | Cheaper: one NAT, no load balancer. | More expensive: load balancer, extra instances, bastion, plus the NAT Gateway (which bills hourly and per GB). |

The production setup costs more, and each extra component also adds something to configure and maintain. In exchange I get better security, uptime and room to grow.

##  Which one I would pick for a real application

I would pick the **production-ready** architecture. Any app holding real users' data needs the smaller attack surface, and the ability to lose an instance without an outage matters as soon as people depend on the app. I would also swap the self-managed nginx for a managed ALB, since it removes a server I would otherwise have to patch and keep alive, and I would put the backend and RDS in Multi-AZ. The basic setup is fine for learning, demos and low-risk prototypes where cost matters most.

## Challenges I faced or could face

- **Locked out of private servers.** With no public IPs, I can't SSH in directly. The fix is the bastion host (or SSM Session Manager), and checking that SG rules allow SSH from the bastion's SG.
- **Private instance can't install packages.** Usually a missing route to the NAT Gateway, or the NAT placed in a private subnet by mistake. I would check the private route table's `0.0.0.0/0` target first, then confirm the NAT is in a public subnet with an Elastic IP.
- **Targets showing "unhealthy".** Typically a wrong health check path/port or a security group that doesn't let the load balancer reach the instance. I'd compare the health check settings against what the app returns using `curl` from inside the VPC, then fix the SG.
- **Backend can't connect to RDS.** Usually the DB security group not referencing the backend SG, or a wrong endpoint or credentials. I'd test with the `mysql` client from the backend and read the error.
- **Surprise bills.** NAT Gateways, load balancers and RDS all charge while they exist. I'd set a billing alert and tear everything down after taking screenshots.

