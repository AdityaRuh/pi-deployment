import { readDeploymentEvents } from "../../../deploymentStore";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET(
  _request: Request,
  context: { params: Promise<{ runId: string }> }
) {
  const { runId } = await context.params;

  try {
    const events = await readDeploymentEvents(runId);
    return Response.json({ runId, events });
  } catch {
    return Response.json(
      { error: `Deployment run not found: ${runId}` },
      { status: 404 }
    );
  }
}
