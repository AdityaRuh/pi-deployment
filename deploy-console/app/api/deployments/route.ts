import { listDeployments } from "../../deploymentStore";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET() {
  const deployments = await listDeployments();
  return Response.json({ deployments });
}
