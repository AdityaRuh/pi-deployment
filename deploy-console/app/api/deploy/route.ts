import type { DeployConfig } from "../../deployEvents";
import { normalizeDeployConfig, startDeploymentRun } from "../../deploymentRunner";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function POST(request: Request) {
  const body = (await request.json().catch(() => ({}))) as DeployConfig;
  const config = normalizeDeployConfig(body);
  const run = await startDeploymentRun(config);

  return Response.json({
    config,
    runId: run.runId,
    streamUrl: `/api/deployments/${encodeURIComponent(run.runId)}/stream`
  });
}
