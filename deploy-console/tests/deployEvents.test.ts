import assert from "node:assert/strict";
import test from "node:test";
import {
  connectionLostEvent,
  isErrorLine,
  nextDeployState,
  redactSensitiveText
} from "../app/deployEvents";

test("redacts GitHub and Cloudflare secrets before logs reach the browser", () => {
  const input = [
    "git clone https://x-access-token:ghp_exampleSecret123456789012345@github.com/ruh-ai/pi-skeleton",
    "GITHUB_TOKEN=github_pat_1234567890abcdefSECRET_moretext",
    "Authorization: Bearer test_cloudflare_token_value"
  ].join("\n");

  const redacted = redactSensitiveText(input);

  assert.equal(redacted.includes("ghp_exampleSecret"), false);
  assert.equal(redacted.includes("github_pat_1234567890"), false);
  assert.equal(redacted.includes("test_cloudflare_token_value"), false);
  assert.match(redacted, /x-access-token:\*\*\*@github\.com/u);
  assert.match(redacted, /GITHUB_TOKEN=\*\*\*/u);
  assert.match(redacted, /Authorization: Bearer \*\*\*/u);
});

test("marks successful exit events as success", () => {
  assert.equal(
    nextDeployState({
      type: "exit",
      code: 0,
      message: "Deployment finished successfully."
    }),
    "success"
  );
});

test("marks failed exit events and stream errors as failed", () => {
  assert.equal(
    nextDeployState({
      type: "exit",
      code: 1,
      message: "Deployment failed with exit code 1."
    }),
    "failed"
  );

  assert.equal(nextDeployState(connectionLostEvent), "failed");
});

test("keeps normal stdout/stderr neutral but highlights real stderr errors", () => {
  assert.equal(
    isErrorLine({
      type: "stderr",
      message: "Container pi-dashboard-frontend Started"
    }),
    false
  );

  assert.equal(
    isErrorLine({
      type: "stderr",
      message: "Error response from daemon: bind: address already in use"
    }),
    true
  );

  assert.equal(
    isErrorLine({
      type: "stderr",
      message: "dependency failed to start: container pi-dashboard-postgres is unhealthy"
    }),
    true
  );
});
