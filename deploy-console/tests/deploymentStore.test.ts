import assert from "node:assert/strict";
import { rm } from "node:fs/promises";
import test from "node:test";
import {
  closeDeploymentLogWriter,
  createDeploymentLogWriter,
  createRunId,
  listDeployments,
  persistDeploymentEvent,
  readDeploymentEvents
} from "../app/deploymentStore";
import { defaultDeployConfig } from "../app/deployEvents";
import { normalizeDeployConfig } from "../app/deploymentRunner";

test("normalizes deploy config with stable defaults", () => {
  assert.deepEqual(normalizeDeployConfig({}), defaultDeployConfig);

  assert.deepEqual(
    normalizeDeployConfig({
      backendPort: "not-a-port",
      frontendPort: "3001",
      postgresPort: "70000",
      repoRef: " feature/test ",
      repoUrl: " https://github.com/ruh-ai/pi-skeleton.git "
    }),
    {
      ...defaultDeployConfig,
      frontendPort: "3001",
      repoRef: "feature/test",
      repoUrl: "https://github.com/ruh-ai/pi-skeleton.git"
    }
  );
});

test("stores deployment events and lists the saved deployment summary", async () => {
  const runId = createRunId();
  const writer = await createDeploymentLogWriter(runId);

  persistDeploymentEvent(writer, runId, {
    type: "status",
    message: "Starting test deployment",
    timestamp: "2026-06-22T10:00:00.000Z"
  });
  persistDeploymentEvent(writer, runId, {
    type: "exit",
    code: 0,
    message: "Deployment finished successfully.",
    timestamp: "2026-06-22T10:00:01.000Z"
  });
  await closeDeploymentLogWriter(writer);

  const events = await readDeploymentEvents(runId);
  const summaries = await listDeployments();
  const summary = summaries.find((item) => item.runId === runId);

  assert.equal(events.length, 2);
  assert.equal(events[0]?.runId, runId);
  assert.equal(summary?.status, "success");
  assert.equal(summary?.lastMessage, "Deployment finished successfully.");

  await rm(`data/deployments/${runId}.jsonl`, { force: true });
});
