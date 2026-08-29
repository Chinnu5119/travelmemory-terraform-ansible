# Deploying TravelMemory (MERN) on AWS with Terraform + Ansible

This repo provisions AWS infrastructure with **Terraform** and configures/deploys the
[TravelMemory](https://github.com/UnpredictablePrashant/TravelMemory) MERN application with
**Ansible**.

```
mern-deploy/
├── README.md
├── terraform/          # Part 1: infrastructure as code
└── ansible/             # Part 2: configuration management & app deployment
```

See `TravelMemory_Deployment_Report.docx` (submitted alongside this repo) for the full
architecture explanation and rationale behind each design decision.

---

## Architecture summary

- One VPC (`10.0.0.0/16`) with a **public subnet** (`10.0.1.0/24`) and a **private subnet** (`10.0.2.0/24`).
- Internet Gateway attached to the VPC; the public subnet's route table sends `0.0.0.0/0` traffic to it.
- NAT Gateway sits in the public subnet; the private subnet's route table sends `0.0.0.0/0` traffic through it, so
  the DB instance can reach the internet (apt/MongoDB repo) without being reachable from it.
- **Web/app EC2 instance** (public subnet, public IP): runs the Node.js/Express backend under PM2 on port 3000,
  and Nginx on port 80 serving the built React frontend.
- **DB EC2 instance** (private subnet, no public IP): runs MongoDB, reachable only from the web server.
- Security groups: `web-sg` allows SSH from your IP only, plus 80/3000 from anywhere; `db-sg` allows SSH and 27017
  **only from `web-sg`** — never from the public internet.
- An IAM role/instance profile attached to both instances grants `AmazonSSMManagedInstanceCore`, so either
  instance (including the private DB host) is reachable via AWS **SSM Session Manager** without SSH or a bastion.

---

## Prerequisites

Install these on your own machine before starting:

| Tool | Check installed | Install from |
|---|---|---|
| AWS CLI v2 | `aws --version` | https://aws.amazon.com/cli/ |
| Terraform >= 1.5 | `terraform -version` | https://developer.hashicorp.com/terraform/install |
| Python 3 + pip | `python3 --version` | https://www.python.org/downloads/ |
| Ansible | `ansible --version` | `pip install ansible-core` |
| Git | `git --version` | https://git-scm.com/downloads |

You also need:
- An AWS account with permissions to create VPCs, subnets, EC2 instances, security groups, and IAM roles.
- An existing EC2 key pair in that account (or create one — see Step 2 below).

---

## Step-by-step: run everything from scratch

### 1. Authenticate the AWS CLI

```bash
aws configure
```
Enter your AWS Access Key ID, Secret Access Key, a default region (e.g. `ap-south-1`), and output format `json`.

Verify:
```bash
aws sts get-caller-identity
```
This should print your AWS account ID and user ARN. If it errors, stop here — nothing below will work
until this succeeds.

### 2. Create an EC2 key pair (skip if you already have one)

```bash
aws ec2 create-key-pair --key-name travelmemory-key \
  --query 'KeyMaterial' --output text > ~/.ssh/travelmemory-key.pem
chmod 400 ~/.ssh/travelmemory-key.pem   # macOS/Linux
```
On Windows (PowerShell), save the key file anywhere convenient and note its path — you'll need it in Step 6.

### 3. Find your public IP (used to restrict SSH to only you)

```bash
curl ifconfig.me
```
Note the result, e.g. `203.0.113.10`.

### 4. Configure Terraform variables

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
```
Edit `terraform.tfvars` and set:
```hcl
key_name = "travelmemory-key"        # from Step 2
my_ip    = "203.0.113.10/32"         # from Step 3 (note the /32 suffix)
```

### 5. Provision the infrastructure

```bash
terraform init
terraform plan      # review what will be created
terraform apply      # type "yes" when prompted
```
This takes roughly 2-4 minutes (the NAT Gateway is the slowest part).

When it finishes, capture the outputs:
```bash
terraform output
```
Note down `web_server_public_ip` and `db_server_private_ip` — you need both in the next step.

### 6. Configure Ansible

```bash
cd ../ansible
ansible-galaxy collection install -r requirements.yml
pip install pymongo   # required by the community.mongodb.mongodb_user module
```

Edit `inventory/hosts.ini`:
```ini
[web]
web-server ansible_host=<web_server_public_ip from Step 5>

[db]
db-server ansible_host=<db_server_private_ip from Step 5>

[web:vars]
ansible_ssh_private_key_file=<path to your .pem file>

[db:vars]
ansible_ssh_private_key_file=<path to your .pem file>
ansible_ssh_common_args='-o ProxyJump=ubuntu@<web_server_public_ip> -o StrictHostKeyChecking=no'
```
Also update `private_key_file` in `ansible.cfg` to the same `.pem` path.

Edit `group_vars/all.yml`:
- Set `db_private_ip` to the same `db_server_private_ip` from Step 5.
- Replace the placeholder `mongo_admin_password` and `mongo_app_password` with real values.

> Ansible reaches the private DB instance via SSH **ProxyJump** through the public web instance — this matches
> exactly what `db-sg` allows (SSH only from `web-sg`), so no extra firewall exception is needed.

### 7. Wait, then test connectivity

Give the EC2 instances ~60-90 seconds after `terraform apply` finishes to complete booting, then:
```bash
ansible web -m ping
ansible db -m ping
```
Both should return `pong`. If `db` fails but `web` succeeds, double-check the `ProxyJump` IP in Step 6.

### 8. Run the full deployment

```bash
ansible-playbook playbooks/site.yml
```
Watch the final recap line — you want `failed=0` for both hosts.

### 9. Verify the app is live

```bash
curl http://<web_server_public_ip>          # should return the React app's HTML
curl http://<web_server_public_ip>:3000     # should return an Express API response
```
Then open `http://<web_server_public_ip>` in a browser. The TravelMemory UI should load; create a trip entry
and confirm it saves and reloads — this proves the full chain (React -> Express -> MongoDB) works end to end.

### 10. Clean up (avoid ongoing AWS charges)

When you're done demoing/grading:
```bash
cd ../terraform
terraform destroy
```
The NAT Gateway in particular is not free-tier eligible and bills hourly while it exists.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `terraform apply` fails with a credentials error | Step 1 not done / expired | Re-run `aws configure` or `aws sso login` |
| `terraform apply` fails on AMI lookup | Region/AZ mismatch | Confirm `availability_zone` in `variables.tf` is a valid AZ in your `aws_region` |
| `ansible web -m ping` hangs or fails | Instance still booting, or wrong key path | Wait longer, re-check `ansible_ssh_private_key_file` path |
| `ansible db -m ping` fails but `web` works | ProxyJump IP wrong/stale | Re-check `ansible_ssh_common_args` in `inventory/hosts.ini` matches the current web public IP |
| App loads but can't save data | Backend can't reach MongoDB | Check `backend/.env` on the web server matches `db_private_ip`; check `mongod` is running on the db server |
| `community.mongodb.mongodb_user` module not found | Collections not installed | Re-run `ansible-galaxy collection install -r requirements.yml` |

---

## Notes / things to double-check before running

- `backend.env.j2` and `frontend.env.j2` assume TravelMemory's backend reads `MONGO_URI`/`PORT` and its frontend
  reads `REACT_APP_BASE_URL` - verify the exact variable names against the repo's own `.env.sample` files before
  running, since upstream repos change over time.
- Secrets in `group_vars/all.yml` are placeholders - replace them, or better, move them into an
  `ansible-vault`-encrypted file for anything beyond a class assignment.
- `terraform.tfvars` and any `*.pem` key files are excluded from git via `.gitignore` - never commit real secrets.
