/**
 * pi extension: the decision-registry records reg keeps, shown to the agent (ADR-0566).
 *
 * Two pi events, each answered by `reg hook`, the command Claude Code's and
 * Codex's hooks run, fed the payload shape it reads:
 *
 *   before_agent_start  a run a user prompt started: the records for the files
 *                       the prompt names, as a message the model reads
 *   tool_result         after `edit` or `write`: the records for the file it
 *                       changed, appended to the tool's result
 *
 * Which reg: REG_BIN when it names one; else the reg of the install this
 * extension is linked into (`reg setup pi` links it from the reg that ran it);
 * else a `reg` on PATH. When none runs, the agent is told once per session,
 * since an extension that cannot run reg otherwise looks like "no record applies".
 *
 * Node built-ins only, and type-only imports from pi, so Node can run this file
 * by stripping its types (tests/test_reg_pi.sh). Every failure leaves pi's own
 * result as it was: an extension must never cost the agent a tool result.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { spawn } from "node:child_process";
import { accessSync, constants, existsSync, realpathSync, statSync } from "node:fs";
import { delimiter, dirname, isAbsolute, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const EDIT_TOOLS = new Set(["edit", "write"]);
const TIMEOUT_MS = 20_000;
const told = new Set<string>();

function here(): string {
  try {
    return dirname(realpathSync(fileURLToPath(import.meta.url)));
  } catch {
    return "";
  }
}

function executable(path: string): boolean {
  try {
    accessSync(path, constants.X_OK);
    return statSync(path).isFile();
  } catch {
    return false;
  }
}

/** The reg of the install this file really lives in: a checkout's reg.py
 *  beside reglib/, or the bin/reg of the environment a wheel is installed in. */
function installReg(): string[] | null {
  let dir = here();
  for (let i = 0; dir && i < 11; i++) {
    if (existsSync(join(dir, "reg.py")) && existsSync(join(dir, "reglib"))) {
      return ["python3", join(dir, "reg.py")];
    }
    if (executable(join(dir, "bin", "reg"))) return [join(dir, "bin", "reg")];
    const up = dirname(dir);
    if (up === dir) break;
    dir = up;
  }
  return null;
}

function onPath(name: string): string | null {
  for (const dir of (process.env.PATH ?? "").split(delimiter)) {
    if (dir && executable(join(dir, name))) return join(dir, name);
  }
  return null;
}

/** The command that runs reg, or null when there is none to run. */
function regCommand(): string[] | null {
  const named = process.env.REG_BIN ?? "";
  if (named) {
    if (!existsSync(named)) return null;
    return named.endsWith(".py") ? ["python3", named] : [named];
  }
  const found = installReg();
  if (found) return found;
  const reg = onPath("reg");
  return reg ? [reg] : null;
}

function run(cmd: string[], input: string, cwd: string): Promise<string> {
  return new Promise((done) => {
    const child = spawn(cmd[0], [...cmd.slice(1), "hook"], { cwd, timeout: TIMEOUT_MS });
    let out = "";
    child.stdout.on("data", (chunk) => { out += chunk; });
    child.on("error", () => done(""));
    child.on("close", () => done(out));
    child.stdin.on("error", () => {});
    child.stdin.end(input);
  });
}

/** `reg hook`'s additionalContext for one Claude-shaped payload, run from
 *  `cwd` so reg finds the repository above it; "" when it has nothing to say. */
async function ask(payload: Record<string, unknown>, cwd: string): Promise<string> {
  const cmd = regCommand();
  if (!cmd) {
    const session = String(payload.session_id ?? "");
    if (told.has(session)) return "";
    told.add(session);
    return "reg hook: no reg CLI was found (REG_BIN unset or wrong, and none beside this " +
      "extension or on PATH), so the decision registry was NOT consulted this session. " +
      "Run `reg query --file <path>` by hand. Said once per session.";
  }
  const out = (await run(cmd, JSON.stringify(payload), cwd)).trim();
  if (!out) return "";
  return String(JSON.parse(out)?.hookSpecificOutput?.additionalContext ?? "");
}

function sessionOf(ctx: any): string {
  try {
    return String(ctx?.sessionManager?.getSessionId?.() ?? "");
  } catch {
    return "";
  }
}

export default function (pi: ExtensionAPI) {
  pi.on("before_agent_start", async (event: any, ctx: any) => {
    if (event?.messageType !== "user" || typeof event.prompt !== "string") return undefined;
    try {
      const text = await ask({ hook_event_name: "UserPromptSubmit", session_id: sessionOf(ctx),
                               prompt: event.prompt }, ctx.cwd);
      return text ? { message: { customType: "chesterton", content: text, display: false } } : undefined;
    } catch {
      return undefined;
    }
  });

  pi.on("tool_result", async (event: any, ctx: any) => {
    if (!EDIT_TOOLS.has(event?.toolName) || event.isError) return undefined;
    const path = event.input?.path;
    if (typeof path !== "string" || !path) return undefined;
    try {
      const file = isAbsolute(path) ? path : resolve(ctx.cwd, path);
      const folder = existsSync(dirname(file)) ? dirname(file) : ctx.cwd;
      const text = await ask({ hook_event_name: "PostToolUse", session_id: sessionOf(ctx),
                               tool_name: `pi:${event.toolName}`, tool_input: { file_path: file } }, folder);
      if (!text) return undefined;
      const content = [...(Array.isArray(event.content) ? event.content : []), { type: "text", text }];
      return event.structuredContent === undefined
        ? { content }
        : { content, structuredContent: event.structuredContent };
    } catch {
      return undefined;
    }
  });
}
