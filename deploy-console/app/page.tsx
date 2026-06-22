"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import {
  connectionLostEvent,
  defaultDeployConfig,
  isErrorLine,
  nextDeployState,
  type DeployConfig,
  type DeployEvent,
  type DeploymentSummary,
  type DeployState,
  type LogLine
} from "./deployEvents";

const formatTime = () =>
  new Intl.DateTimeFormat(undefined, {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit"
  }).format(new Date());

const formatEventTime = (timestamp?: string) => {
  if (!timestamp) return formatTime();
  return new Intl.DateTimeFormat(undefined, {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit"
  }).format(new Date(timestamp));
};

export default function Home() {
  const [state, setState] = useState<DeployState>("idle");
  const [logs, setLogs] = useState<LogLine[]>([]);
  const [deployments, setDeployments] = useState<DeploymentSummary[]>([]);
  const [deployConfig, setDeployConfig] = useState<Required<DeployConfig>>(defaultDeployConfig);
  const [selectedRunId, setSelectedRunId] = useState<string | null>(null);
  const sourceRef = useRef<EventSource | null>(null);
  const bottomRef = useRef<HTMLDivElement | null>(null);

  const lastMessage = useMemo(() => {
    if (!logs.length) return "No deployment has been started yet.";
    return logs[logs.length - 1]?.message ?? "";
  }, [logs]);

  useEffect(() => {
    bottomRef.current?.scrollIntoView({ block: "end" });
  }, [logs]);

  useEffect(() => {
    return () => sourceRef.current?.close();
  }, []);

  const refreshDeployments = async () => {
    const response = await fetch("/api/deployments", { cache: "no-store" });
    if (!response.ok) return [];
    const payload = (await response.json()) as {
      deployments: DeploymentSummary[];
    };
    setDeployments(payload.deployments);
    return payload.deployments;
  };

  const restoreEvents = (events: DeployEvent[]) => {
    setLogs(
      events.map((event, index) => ({
        ...event,
        id: index + 1,
        message: `[${formatEventTime(event.timestamp)}] ${event.message}`
      }))
    );
  };

  const connectToRunStream = (runId: string, clearLogs = true) => {
    sourceRef.current?.close();
    setSelectedRunId(runId);
    setState("running");
    if (clearLogs) setLogs([]);

    const source = new EventSource(`/api/deployments/${encodeURIComponent(runId)}/stream`);
    sourceRef.current = source;

    const onEvent = (message: MessageEvent<string>) => {
      const parsed = JSON.parse(message.data) as DeployEvent;
      addLine(parsed);

      const nextState = nextDeployState(parsed);
      if (nextState) {
        setState(nextState);
        source.close();
        void refreshDeployments();
      }
    };

    for (const eventName of ["status", "stdout", "stderr", "exit", "error"]) {
      source.addEventListener(eventName, onEvent);
    }

    source.onerror = () => {
      if (sourceRef.current !== source) return;
      addLine(connectionLostEvent);
      setState("failed");
      source.close();
      void refreshDeployments();
    };
  };

  const loadDeploymentSnapshot = async (runId: string, summary?: DeploymentSummary) => {
    const response = await fetch(`/api/deployments/${encodeURIComponent(runId)}`, {
      cache: "no-store"
    });
    if (!response.ok) return;

    const payload = (await response.json()) as {
      events: DeployEvent[];
    };

    setSelectedRunId(runId);
    restoreEvents(payload.events);
    setState(summary?.status ?? "idle");
  };

  const showDeployment = async (runId: string) => {
    const summary = deployments.find((deployment) => deployment.runId === runId);
    if (summary?.status === "running") {
      connectToRunStream(runId);
      return;
    }

    sourceRef.current?.close();
    await loadDeploymentSnapshot(runId, summary);
  };

  useEffect(() => {
    void (async () => {
      const items = await refreshDeployments();
      if (items[0]) {
        if (items[0].status === "running") {
          connectToRunStream(items[0].runId);
        } else {
          await loadDeploymentSnapshot(items[0].runId, items[0]);
        }
      }
    })();
  }, []);

  const addLine = (line: DeployEvent) => {
    if (line.runId) setSelectedRunId(line.runId);
    setLogs((current) => [
      ...current,
      {
        ...line,
        id: current.length + 1,
        message: `[${formatEventTime(line.timestamp)}] ${line.message}`
      }
    ]);
  };

  const updateDeployConfig = (key: keyof Required<DeployConfig>, value: string) => {
    setDeployConfig((current) => ({
      ...current,
      [key]: value
    }));
  };

  const runDeploy = async () => {
    sourceRef.current?.close();
    setLogs([]);
    setState("running");
    setSelectedRunId(null);

    const response = await fetch("/api/deploy", {
      body: JSON.stringify(deployConfig),
      headers: {
        "Content-Type": "application/json"
      },
      method: "POST"
    });

    if (!response.ok) {
      addLine(connectionLostEvent);
      setState("failed");
      void refreshDeployments();
      return;
    }

    const payload = (await response.json()) as {
      runId: string;
      streamUrl: string;
    };

    connectToRunStream(payload.runId, false);
  };

  return (
    <main className="page">
      <section className="header">
        <div>
          <span className="eyebrow">PI Skeleton</span>
          <h1>Terraform and deployment console</h1>
          <p>Run Terraform first, then Docker deployment, and watch every line stream live.</p>
        </div>
        <button
          className="runButton"
          disabled={state === "running"}
          onClick={runDeploy}
        >
          {state === "running" ? "Running..." : "Run Terraform + deploy"}
        </button>
      </section>

      <section className="grid">
        <aside className="statusCard">
          <h2>Status</h2>
          <div className={`statusPill ${state}`}>
            <span />
            {state}
          </div>
          <p>{lastMessage}</p>
          <div className="configPanel">
            <strong>Deploy config</strong>
            <label>
              GitHub repo URL
              <input
                onChange={(event) => updateDeployConfig("repoUrl", event.target.value)}
                value={deployConfig.repoUrl}
              />
            </label>
            <label>
              Branch / ref
              <input
                onChange={(event) => updateDeployConfig("repoRef", event.target.value)}
                value={deployConfig.repoRef}
              />
            </label>
            <div className="portGrid">
              <label>
                Frontend
                <input
                  onChange={(event) => updateDeployConfig("frontendPort", event.target.value)}
                  value={deployConfig.frontendPort}
                />
              </label>
              <label>
                Backend
                <input
                  onChange={(event) => updateDeployConfig("backendPort", event.target.value)}
                  value={deployConfig.backendPort}
                />
              </label>
              <label>
                Postgres
                <input
                  onChange={(event) => updateDeployConfig("postgresPort", event.target.value)}
                  value={deployConfig.postgresPort}
                />
              </label>
            </div>
            <label>
              Cloudflare hostname
              <input
                onChange={(event) => updateDeployConfig("cloudflareHostname", event.target.value)}
                placeholder="pi-skeleton.rapidinnovation.dev"
                value={deployConfig.cloudflareHostname}
              />
            </label>
          </div>
          <div className="history">
            <div className="historyHeader">
              <strong>Deployment history</strong>
              <button onClick={() => void refreshDeployments()} type="button">
                Refresh
              </button>
            </div>
            {deployments.length === 0 ? (
              <p className="historyEmpty">No saved deployments yet.</p>
            ) : (
              <div className="historyList">
                {deployments.map((deployment) => (
                  <button
                    className={`historyItem ${deployment.status} ${
                      deployment.runId === selectedRunId ? "selected" : ""
                    }`}
                    key={deployment.runId}
                    onClick={() => void showDeployment(deployment.runId)}
                    type="button"
                  >
                    <span>{deployment.runId}</span>
                    <small>{deployment.status}</small>
                  </button>
                ))}
              </div>
            )}
          </div>
          <div className="ports">
            <strong>Expected ports</strong>
            <code>Console: http://localhost:3000</code>
            <code>Frontend: http://localhost:3000</code>
            <code>Backend: http://localhost:8000</code>
            <code>Postgres: localhost:55432</code>
          </div>
        </aside>

        <section className="logCard">
          <h2>Live output</h2>
          <div className="terminal">
            {logs.length === 0 ? (
              <p className="placeholder">Click Run Terraform + deploy to start streaming output.</p>
            ) : (
              logs.map((line) => (
                <div
                  className={`logLine ${line.type} ${
                    isErrorLine(line) ? "danger" : ""
                  }`}
                  key={line.id}
                >
                  <span className="dot" />
                  <span>{line.message}</span>
                </div>
              ))
            )}
            <div ref={bottomRef} />
          </div>
        </section>
      </section>
    </main>
  );
}
