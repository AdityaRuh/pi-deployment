# PI Skeleton Deploy Console

Standalone Next.js app for running `../scripts/terraform-then-deploy.sh` and
streaming every Terraform and deployment line to the browser.

```bash
npm install
npm run dev
```

Open:

```txt
http://localhost:8787
```

Click `Run Terraform + deploy`.

The deploy button now starts a run with:

```txt
POST /api/deploy
```

Optional JSON fields:

```json
{
  "repoUrl": "https://github.com/ruh-ai/pi-skeleton.git",
  "repoRef": "dev",
  "frontendPort": "3000",
  "backendPort": "8000",
  "postgresPort": "55432",
  "cloudflareHostname": "pi-skeleton.rapidinnovation.dev"
}
```

All fields are optional. If `repoUrl` is empty, the current default repo is
used: `https://github.com/ruh-ai/pi-skeleton.git`.

The response includes a `runId`, and logs stream from:

```txt
GET /api/deployments/<deployment-id>/stream
```

## Saved Deployment Logs

Each run gets a unique deployment ID and is saved as JSONL:

```txt
data/deployments/<deployment-id>.jsonl
```

The frontend uses these APIs to restore logs after refresh:

```txt
GET /api/deployments
GET /api/deployments/<deployment-id>
```

`data/deployments/` is intentionally gitignored because it contains local run
history.

## Runtime Tokens

Start the deploy console with a GitHub token so the VM can pull the private repo:

```bash
GITHUB_TOKEN="github_pat_or_classic_pat" npm run dev -- --port 3000
```

To also connect the deployed VM to Cloudflare Tunnel after Docker is healthy,
pass the tunnel connector token from the Cloudflare tunnel screen:

```bash
GITHUB_TOKEN="github_pat_or_classic_pat" \
CLOUDFLARE_TUNNEL_TOKEN="eyJhIjoi..." \
CLOUDFLARE_HOSTNAME="pi-skeleton.rapidinnovation.dev" \
npm run dev -- --port 3000
```

`CLOUDFLARE_TUNNEL_TOKEN` is the token from the `cloudflared service install`
command. Do not commit it or paste it into logs.

The Cloudflare route should point to:

```txt
https://pi-skeleton.rapidinnovation.dev -> http://localhost:3000
```

Alternatively, let the script create/find the Cloudflare Tunnel and DNS route
through the Cloudflare API:

```bash
GITHUB_TOKEN="github_pat_or_classic_pat" \
CF_API_TOKEN="cfat_cloudflare_api_token" \
CLOUDFLARE_ACCOUNT_ID="8d89df7912fbbb8569573014b51975f3" \
CLOUDFLARE_HOSTNAME="pi-skeleton.rapidinnovation.dev" \
CLOUDFLARE_ZONE_NAME="rapidinnovation.dev" \
CLOUDFLARE_TUNNEL_NAME="pi-skeleton-dashboard" \
npm run dev -- --port 3000
```

The API token needs:

```txt
Account -> Cloudflare Tunnel -> Read
Account -> Cloudflare Tunnel -> Edit
Zone -> Zone -> Read
Zone -> DNS -> Read
Zone -> DNS -> Edit
```

You can use `CLOUDFLARE_ZONE_ID` instead of `CLOUDFLARE_ZONE_NAME` if you
already know the zone ID.

If Terraform is missing on macOS, the pipeline tries to install it with:

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
```

You still need to provide real GCP values in:

```txt
../terraform/gcp/terraform.tfvars
```

At minimum:

```hcl
project_id = "your-real-gcp-project-id"
```

For credentials, preferred ADC flow:

```bash
gcloud auth application-default login
```

Or use one of:

```bash
export GOOGLE_APPLICATION_CREDENTIALS="/absolute/path/to/service-account.json"
```

or:

```hcl
credentials_file = "/absolute/path/to/service-account.json"
```
