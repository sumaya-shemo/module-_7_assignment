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

## 12. Known limitations of this design (good material for Part C)

- **`lb-nginx` is a single point of failure.** Mitigation: run two nginx nodes in both AZs with keepalived and an Elastic IP failover, or replace it with an ALB.
- **NAT Gateway in one AZ** is also a single point of failure for outbound traffic; production would use one per AZ.
- **Passive health checks only:** nginx notices a bad backend only when a real request fails.
- **Manual patching and scaling:** no Auto Scaling; each server is maintained by hand (an AMI plus Launch Template would help).

---

