# PI Skeleton on GCP with Terraform

This Terraform setup creates one Google Compute Engine VM for PI Skeleton.
It does not deploy the application code.
It uses an already-existing VPC network.

## What It Creates

- Ubuntu VM
- Docker + Docker Compose
- Bun
- An empty `/opt/pi-skeleton` folder where you can later copy or clone the app

## What It Does Not Create

- VPC network
- Subnet
- Firewall rules

## Ports

- Frontend: `3000`
- Backend: `8000`
- Postgres: `55432`

## How To Use

Authenticate with GCP using ADC:

```bash
gcloud auth application-default login
```

Terraform will automatically use your Application Default Credentials.

Alternative service-account JSON auth:

```bash
export GOOGLE_APPLICATION_CREDENTIALS="/absolute/path/to/service-account.json"
```

Create your variables file:

```bash
cd terraform/gcp
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
project_id = "your-gcp-project-id"
existing_network_name = "your-existing-vpc-name"
```

If your VPC is custom-mode, also set:

```hcl
existing_subnetwork_name = "your-existing-subnet-name"
```

If you do not want to use ADC or `GOOGLE_APPLICATION_CREDENTIALS`, you can put the
credentials path in `terraform.tfvars` instead:

```hcl
credentials_file = "/absolute/path/to/service-account.json"
```

Deploy:

```bash
terraform init
terraform plan
terraform apply
```

After apply finishes, Terraform prints:

- `frontend_url`
- `backend_health_url`
- `instance_external_ip`

## Destroy

```bash
terraform destroy
```

## Beginner Note

Terraform only creates and prepares the cloud machine.

Deployment is separate. After the VM is created, you can SSH into it, copy or
clone your app, then run your deployment script manually:

```bash
scripts/deploy-local-docker.sh
```

## Service Account Permissions

For this setup, Terraform needs permission to create a VM and attach it to an
existing VPC/subnet. It does not need permission to create a VPC.

Useful permissions:

- `compute.instances.create`
- `compute.instances.get`
- `compute.instances.delete`
- `compute.disks.create`
- `compute.disks.get`
- `compute.disks.delete`
- `compute.networks.get`
- `compute.subnetworks.get`
- `compute.subnetworks.use`

You do not need `Service Account Admin`, because this Terraform no longer
creates or manages a custom service account.
