// OpenCode server plugin: reports ChatGPT (Codex) plan usage limits for the
// active OpenAI sign-in. Adds a `codex_usage` tool, a `/codex-usage` command,
// and a `codex-usage.get` RPC (POST /api/rpc/codex-usage/get).
//
// The numbers come from https://chatgpt.com/backend-api/wham/usage, the
// unofficial endpoint behind Codex CLI's /status. The OAuth token stays in
// this process; only the formatted usage leaves it.

const USAGE_URL = "https://chatgpt.com/backend-api/wham/usage";
const TIMEOUT_MS = 10_000;

const empty = { type: "object", additionalProperties: false };

const UsageRpc = {
  id: "codex-usage",
  events: {},
  methods: {
    get: {
      input: empty,
      output: {
        type: "object",
        properties: {
          text: { type: "string" },
          usage: { type: ["object", "null"] },
        },
        required: ["text", "usage"],
      },
    },
  },
};

const isRecord = (value) => typeof value === "object" && value !== null && !Array.isArray(value);

// Older credentials only carry the account ID inside the access token's claims.
const accountIdFromToken = (access) => {
  const claims = access.split(".")[1];
  if (!claims) return undefined;
  try {
    const payload = JSON.parse(Buffer.from(claims, "base64url").toString("utf8"));
    const id = payload?.["https://api.openai.com/auth"]?.chatgpt_account_id;
    return typeof id === "string" && id !== "" ? id : undefined;
  } catch {
    return undefined;
  }
};

const windowName = (seconds, fallback) => {
  if (!Number.isFinite(seconds) || seconds <= 0) return fallback;
  const hours = Math.round(seconds / 3600);
  if (hours === 168) return "weekly";
  if (hours >= 24 && hours % 24 === 0) return `${hours / 24}d`;
  return `${hours}h`;
};

const duration = (ms) => {
  if (ms <= 0) return "now";
  const minutes = Math.round(ms / 60_000);
  const d = Math.floor(minutes / 1440);
  const h = Math.floor((minutes % 1440) / 60);
  const m = minutes % 60;
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m`;
};

const parseWindow = (raw, fallback) => {
  if (!isRecord(raw)) return null;
  const used = Number.isFinite(raw.used_percent) ? raw.used_percent : null;
  const resetAt = Number.isFinite(raw.reset_at) && raw.reset_at > 0 ? raw.reset_at * 1000 : null;
  return { name: windowName(raw.limit_window_seconds, fallback), usedPercent: used, resetAt };
};

const summarize = (payload) => {
  const rate = isRecord(payload.rate_limit) ? payload.rate_limit : {};
  const windows = [parseWindow(rate.primary_window, "primary"), parseWindow(rate.secondary_window, "secondary")].filter(
    Boolean,
  );
  return {
    plan: typeof payload.plan_type === "string" ? payload.plan_type : null,
    allowed: typeof rate.allowed === "boolean" ? rate.allowed : null,
    limitReached: typeof rate.limit_reached === "boolean" ? rate.limit_reached : null,
    windows,
  };
};

const format = (usage, now = Date.now()) => {
  const lines = [`ChatGPT Codex usage${usage.plan ? ` (${usage.plan})` : ""}`];
  if (usage.windows.length === 0) lines.push("  no limit windows reported");
  for (const w of usage.windows) {
    const used = w.usedPercent === null ? "unknown" : `${Math.round(w.usedPercent)}% used`;
    const reset = w.resetAt === null ? "" : `, resets in ${duration(w.resetAt - now)}`;
    lines.push(`  ${w.name}: ${used}${reset}`);
  }
  if (usage.limitReached || usage.allowed === false) lines.push("  limit reached: requests are blocked until a reset");
  return lines.join("\n");
};

const readUsage = async (ctx, signal) => {
  const connection = await ctx.integration.connection.active("openai");
  const credential = connection ? await ctx.integration.connection.resolve(connection) : undefined;
  if (credential?.type !== "oauth" || !credential.access) {
    return { text: "No ChatGPT sign-in is active for OpenAI. Connect one with /connect.", usage: null };
  }

  const stored = credential.metadata?.accountId ?? credential.metadata?.accountID;
  const accountId = typeof stored === "string" && stored !== "" ? stored : accountIdFromToken(credential.access);
  if (!accountId) return { text: "The ChatGPT sign-in has no account ID; sign in again with /connect.", usage: null };

  const timeout = AbortSignal.timeout(TIMEOUT_MS);
  const response = await fetch(USAGE_URL, {
    headers: {
      Authorization: `Bearer ${credential.access}`,
      "ChatGPT-Account-Id": accountId,
      "User-Agent": "opencode-codex-usage",
      Accept: "application/json",
    },
    redirect: "error",
    signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
  });

  if (response.status === 401 || response.status === 403) {
    return {
      text: `ChatGPT rejected the sign-in (HTTP ${response.status}). Send any message with an OpenAI model to refresh it, or reconnect with /connect.`,
      usage: null,
    };
  }
  if (!response.ok) return { text: `ChatGPT usage request failed (HTTP ${response.status}).`, usage: null };

  const payload = await response.json();
  if (!isRecord(payload)) return { text: "ChatGPT returned an unexpected usage response.", usage: null };
  const usage = summarize(payload);
  return { text: format(usage), usage };
};

const safeRead = async (ctx, signal) => {
  try {
    return await readUsage(ctx, signal);
  } catch (error) {
    const reason = error?.name === "TimeoutError" ? "timed out" : (error?.message ?? String(error));
    return { text: `Could not read ChatGPT usage: ${reason}`, usage: null };
  }
};

export default {
  id: "codex-usage",
  async setup(ctx) {
    const rpc = await ctx.rpc.register(UsageRpc, {
      get: async (_input, { signal }) => safeRead(ctx, signal),
    });

    const tools = await ctx.tool.transform((editor) => {
      editor.add({
        name: "codex_usage",
        description:
          "Show the user's ChatGPT/Codex subscription usage limits: percent used in the 5-hour and weekly windows and when each resets.",
        input: empty,
        execute: async (_input, context) => ({ content: (await safeRead(ctx, context.signal)).text }),
      });
    });

    const commands = await ctx.command.transform((editor) => {
      editor.add({
        name: "codex-usage",
        description: "Show ChatGPT Codex usage limits",
        execute: async ({ sessionID }) => {
          const { text } = await safeRead(ctx);
          await ctx.session.synthetic({ sessionID, text, description: "ChatGPT usage", resume: false });
        },
      });
    });

    return async () => {
      await Promise.all([rpc.dispose(), tools.dispose(), commands.dispose()]);
    };
  },
};
