import type { DeployEvent } from "../../../../deployEvents";
import {
  appendDeploymentEvent,
  readDeploymentEvents
} from "../../../../deploymentStore";
import { subscribeToDeploymentRun } from "../../../../deploymentRunner";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const encoder = new TextEncoder();

const formatEvent = (event: DeployEvent) =>
  encoder.encode(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`);

const streamHeaders = {
  "Cache-Control": "no-cache, no-transform",
  Connection: "keep-alive",
  "Content-Type": "text/event-stream; charset=utf-8",
  "X-Accel-Buffering": "no"
};

export async function GET(
  _request: Request,
  context: { params: Promise<{ runId: string }> }
) {
  const { runId } = await context.params;
  let closed = false;
  let unsubscribe: (() => void) | null = null;

  const stream = new ReadableStream<Uint8Array>({
    async start(controller) {
      const send = (event: DeployEvent) => {
        if (!closed) controller.enqueue(formatEvent(event));
      };

      try {
        const savedEvents = await readDeploymentEvents(runId);
        for (const event of savedEvents) {
          send(event);
        }

        const lastEvent = savedEvents.at(-1);
        if (lastEvent?.type === "exit" || lastEvent?.type === "error") {
          closed = true;
          controller.close();
          return;
        }

        unsubscribe = subscribeToDeploymentRun(runId, (event) => {
          send(event);
          if (event.type === "exit" || event.type === "error") {
            unsubscribe?.();
            closed = true;
            controller.close();
          }
        });

        if (!unsubscribe) {
          const staleRunEvent = await appendDeploymentEvent(runId, {
            type: "error",
            runId,
            message:
              "This deployment is marked running, but no live server process is attached. Start a new deployment if it is no longer progressing."
          });
          send(staleRunEvent);
          closed = true;
          controller.close();
        }
      } catch {
        send({
          type: "error",
          runId,
          message: `Deployment run not found: ${runId}`
        });
        closed = true;
        controller.close();
      }
    },
    cancel() {
      closed = true;
      unsubscribe?.();
    }
  });

  return new Response(stream, {
    headers: streamHeaders
  });
}
