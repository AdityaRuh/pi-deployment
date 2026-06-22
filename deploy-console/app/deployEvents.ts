export type LogType = "status" | "stdout" | "stderr" | "exit" | "error";
export type DeployState = "idle" | "running" | "success" | "failed";

export type DeployEvent = {
  type: LogType;
  message: string;
  code?: number | null;
  runId?: string;
  timestamp?: string;
};

export type LogLine = DeployEvent & {
  id: number;
};

const secretPatterns = [
  /\bghp_[A-Za-z0-9_]{20,}\b/gu,
  /\bgithub_pat_[A-Za-z0-9_]{20,}\b/gu,
  /\bgho_[A-Za-z0-9_]{20,}\b/gu,
  /\bghu_[A-Za-z0-9_]{20,}\b/gu,
  /\bghs_[A-Za-z0-9_]{20,}\b/gu,
  /\bghr_[A-Za-z0-9_]{20,}\b/gu,
  /\bcfat_[A-Za-z0-9_-]{20,}\b/gu,
  /\beyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/gu
];

export const redactSensitiveText = (value: string) => {
  let redacted = value
    .replace(
      /https:\/\/x-access-token:[^@\s]+@github\.com/gu,
      "https://x-access-token:***@github.com"
    )
    .replace(/(Authorization:\s*Bearer\s+)[^\s"']+/giu, "$1***")
    .replace(/((?:CF_API_TOKEN|CLOUDFLARE_API_TOKEN|GITHUB_TOKEN|GITHUB_PAT)=)[^\s"']+/giu, "$1***");

  for (const pattern of secretPatterns) {
    redacted = redacted.replace(pattern, "***");
  }

  return redacted;
};

export const isErrorLine = (line: Pick<LogLine, "type" | "message" | "code">) => {
  if (line.type === "error") return true;
  if (line.type === "exit") return line.code !== 0;
  if (line.type !== "stderr") return false;
  return /\b(error|failed|failure|denied|forbidden|cannot|could not|timed out|unhealthy|exited \([1-9]\d*\)|exit code [1-9]\d*)\b/iu.test(
    line.message
  );
};

export const nextDeployState = (event: DeployEvent): DeployState | null => {
  if (event.type === "exit") return event.code === 0 ? "success" : "failed";
  if (event.type === "error") return "failed";
  return null;
};

export const connectionLostEvent: DeployEvent = {
  type: "error",
  message: "Connection to the deployment stream was lost."
};

export type DeploymentSummary = {
  runId: string;
  status: DeployState;
  startedAt: string;
  finishedAt?: string;
  lastMessage: string;
};

export type DeployConfig = {
  repoUrl?: string;
  repoRef?: string;
  frontendPort?: string;
  backendPort?: string;
  postgresPort?: string;
  cloudflareHostname?: string;
};

export type NormalizedDeployConfig = Required<DeployConfig>;

export const defaultDeployConfig: NormalizedDeployConfig = {
  repoUrl: "https://github.com/ruh-ai/pi-skeleton.git",
  repoRef: "dev",
  frontendPort: "3000",
  backendPort: "8000",
  postgresPort: "55432",
  cloudflareHostname: ""
};
