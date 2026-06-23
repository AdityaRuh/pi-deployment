import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import path from "node:path";
import type { WriteStream } from "node:fs";
import {
  defaultDeployConfig,
  type DeployConfig,
  type DeployEvent,
  type NormalizedDeployConfig
} from "./deployEvents";
import {
  closeDeploymentLogWriter,
  createDeploymentLogWriter,
  createRunId,
  persistDeploymentEvent
} from "./deploymentStore";

const repoRoot = path.resolve(process.cwd(), "..");
const pipelineScript = path.join(repoRoot, "scripts", "terraform-then-deploy.sh");

type Subscriber = (event: DeployEvent) => void;

type DeploymentRun = {
  child: ChildProcessWithoutNullStreams;
  config: NormalizedDeployConfig;
  finished: boolean;
  runId: string;
  subscribers: Set<Subscriber>;
  writer: WriteStream;
};

declare global {
  // eslint-disable-next-line no-var
  var piDeploymentRuns: Map<string, DeploymentRun> | undefined;
}

const runs = globalThis.piDeploymentRuns ?? new Map<string, DeploymentRun>();
globalThis.piDeploymentRuns = runs;

const splitLines = (chunk: Buffer) =>
  chunk
    .toString("utf8")
    .split(/\r?\n/u)
    .filter(Boolean);

const stringValue = (value: unknown) => (typeof value === "string" ? value.trim() : "");

const cleanPort = (value: unknown, fallback: string) => {
  const port = stringValue(value);
  if (!/^\d{2,5}$/u.test(port)) return fallback;
  const numberPort = Number(port);
  if (numberPort < 1 || numberPort > 65535) return fallback;
  return port;
};

const cloudflareHostnameFromEnv = () =>
  stringValue(process.env.CLOUDFLARE_HOSTNAME);

export const normalizeDeployConfig = (input: DeployConfig = {}): NormalizedDeployConfig => {
  const repoUrl = stringValue(input.repoUrl) || defaultDeployConfig.repoUrl;
  const repoRef = stringValue(input.repoRef) || defaultDeployConfig.repoRef;
  const cloudflareHostname = stringValue(input.cloudflareHostname);

  return {
    repoUrl,
    repoRef,
    frontendPort: cleanPort(input.frontendPort, defaultDeployConfig.frontendPort),
    backendPort: cleanPort(input.backendPort, defaultDeployConfig.backendPort),
    postgresPort: cleanPort(input.postgresPort, defaultDeployConfig.postgresPort),
    cloudflareHostname
  };
};

const publish = (run: DeploymentRun, event: DeployEvent) => {
  const storedEvent = persistDeploymentEvent(run.writer, run.runId, event);
  for (const subscriber of run.subscribers) {
    subscriber(storedEvent);
  }
};

export const startDeploymentRun = async (input: DeployConfig = {}) => {
  const config = normalizeDeployConfig(input);
  const effectiveCloudflareHostname = config.cloudflareHostname || cloudflareHostnameFromEnv();
  const runId = createRunId();
  const writer = await createDeploymentLogWriter(runId);
  const child = spawn("bash", [pipelineScript], {
    cwd: repoRoot,
    env: {
      ...process.env,
      BACKEND_HOST_PORT: config.backendPort,
      ...(config.cloudflareHostname ? { CLOUDFLARE_HOSTNAME: config.cloudflareHostname } : {}),
      FRONTEND_HOST_PORT: config.frontendPort,
      FORCE_COLOR: "0",
      POSTGRES_HOST_PORT: config.postgresPort,
      REPO_REF: config.repoRef,
      REPO_URL: config.repoUrl
    }
  });

  const run: DeploymentRun = {
    child,
    config,
    finished: false,
    runId,
    subscribers: new Set(),
    writer
  };

  runs.set(runId, run);

  publish(run, {
    type: "status",
    runId,
    message: `Starting Terraform + deployment pipeline: ${pipelineScript}`
  });
  publish(run, {
    type: "status",
    runId,
    message: `Deploy config: repo=${config.repoUrl}, ref=${config.repoRef}, frontend=${config.frontendPort}, backend=${config.backendPort}, postgres=${config.postgresPort}`
  });
  if (effectiveCloudflareHostname) {
    publish(run, {
      type: "status",
      runId,
      message: `Cloudflare hostname: ${effectiveCloudflareHostname}`
    });
  }

  child.stdout.on("data", (chunk: Buffer) => {
    for (const line of splitLines(chunk)) {
      publish(run, { type: "stdout", message: line });
    }
  });

  child.stderr.on("data", (chunk: Buffer) => {
    for (const line of splitLines(chunk)) {
      publish(run, { type: "stderr", message: line });
    }
  });

  child.on("error", (error) => {
    publish(run, { type: "error", message: error.message });
  });

  child.on("close", (code) => {
    publish(run, {
      type: "exit",
      code,
      message:
        code === 0
          ? "Deployment finished successfully."
          : `Deployment failed with exit code ${code}.`
    });
    run.finished = true;
    void closeDeploymentLogWriter(writer);
  });

  return run;
};

export const subscribeToDeploymentRun = (runId: string, subscriber: Subscriber) => {
  const run = runs.get(runId);
  if (!run || run.finished) return null;

  run.subscribers.add(subscriber);
  return () => {
    run.subscribers.delete(subscriber);
  };
};
