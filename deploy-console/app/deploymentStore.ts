import { mkdir, readdir, readFile } from "node:fs/promises";
import { createWriteStream, type WriteStream } from "node:fs";
import path from "node:path";
import {
  nextDeployState,
  redactSensitiveText,
  type DeployEvent,
  type DeploymentSummary,
  type DeployState
} from "./deployEvents";

const dataDir = path.join(process.cwd(), "data", "deployments");

export const createRunId = () => {
  const stamp = new Date()
    .toISOString()
    .replace(/[-:]/gu, "")
    .replace(/\.\d{3}Z$/u, "Z");
  return `dep_${stamp}_${Math.random().toString(36).slice(2, 8)}`;
};

export const deploymentLogPath = (runId: string) => {
  if (!/^dep_[A-Za-z0-9_]+$/u.test(runId)) {
    throw new Error("Invalid deployment run id");
  }
  return path.join(dataDir, `${runId}.jsonl`);
};

export const prepareDeploymentStore = async () => {
  await mkdir(dataDir, { recursive: true });
};

export const createDeploymentLogWriter = async (runId: string) => {
  await prepareDeploymentStore();
  return createWriteStream(deploymentLogPath(runId), { flags: "a" });
};

export const closeDeploymentLogWriter = async (writer: WriteStream) =>
  new Promise<void>((resolve, reject) => {
    writer.end((error?: Error | null) => {
      if (error) reject(error);
      else resolve();
    });
  });

export const persistDeploymentEvent = (
  writer: WriteStream,
  runId: string,
  event: DeployEvent
) => {
  const storedEvent: DeployEvent = {
    ...event,
    runId,
    timestamp: event.timestamp ?? new Date().toISOString(),
    message: redactSensitiveText(event.message)
  };

  writer.write(`${JSON.stringify(storedEvent)}\n`);
  return storedEvent;
};

export const appendDeploymentEvent = async (runId: string, event: DeployEvent) => {
  const writer = await createDeploymentLogWriter(runId);
  const storedEvent = persistDeploymentEvent(writer, runId, event);
  await closeDeploymentLogWriter(writer);
  return storedEvent;
};

export const readDeploymentEvents = async (runId: string) => {
  const content = await readFile(deploymentLogPath(runId), "utf8");
  return content
    .split(/\r?\n/u)
    .filter(Boolean)
    .map((line) => JSON.parse(line) as DeployEvent);
};

const summarizeEvents = (runId: string, events: DeployEvent[]): DeploymentSummary => {
  const first = events[0];
  const last = events.at(-1);
  let status: DeployState = "running";

  for (const event of events) {
    const nextState = nextDeployState(event);
    if (nextState) status = nextState;
  }

  return {
    runId,
    status,
    startedAt: first?.timestamp ?? new Date(0).toISOString(),
    finishedAt: status === "running" ? undefined : last?.timestamp,
    lastMessage: last?.message ?? "No logs recorded yet."
  };
};

export const listDeployments = async () => {
  await prepareDeploymentStore();
  const files = await readdir(dataDir);
  const summaries = await Promise.all(
    files
      .filter((file) => file.endsWith(".jsonl"))
      .map(async (file) => {
        const runId = file.replace(/\.jsonl$/u, "");
        try {
          const events = await readDeploymentEvents(runId);
          return summarizeEvents(runId, events);
        } catch {
          return null;
        }
      })
  );

  return summaries
    .filter((summary): summary is DeploymentSummary => Boolean(summary))
    .sort((a, b) => b.startedAt.localeCompare(a.startedAt));
};
