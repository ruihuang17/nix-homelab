// Stateless Streamable HTTP MCP endpoint with one tool, discord_send. It
// answers every POST with a single JSON response and never opens an SSE
// stream, which the spec allows for servers that do not push.

export type SendArgs = { channel: string; thread?: string; text: string; files?: string[] };

const PROTOCOL = "2025-06-18";

const tool = {
  name: "discord_send",
  description:
    "Post a message to Discord as the bot. Use it to deliver scheduled-job results or notify the user. " +
    "`channel` is a channel ID (or a DM channel ID); `thread` posts into an existing thread under that channel. " +
    "Text longer than 2000 characters is split. `files` are absolute paths on this host to attach (max 10, 25 MB each). " +
    "Only the configured allowlisted channels are accepted.",
  inputSchema: {
    type: "object",
    properties: {
      channel: { type: "string", description: "Discord channel ID" },
      thread: { type: "string", description: "Optional thread ID inside the channel" },
      text: { type: "string", description: "Message text (Discord markdown)" },
      files: { type: "array", items: { type: "string" }, description: "Absolute file paths to attach" },
    },
    required: ["channel", "text"],
    additionalProperties: false,
  },
};

type Rpc = { jsonrpc: "2.0"; id?: string | number | null; method: string; params?: any };

export function startMcp(opts: {
  port: number;
  token: string;
  send: (args: SendArgs) => Promise<string>;
}) {
  const reply = (id: Rpc["id"], body: { result?: unknown; error?: { code: number; message: string } }) => ({
    jsonrpc: "2.0",
    id: id ?? null,
    ...body,
  });

  async function handle(msg: Rpc) {
    switch (msg.method) {
      case "initialize":
        return reply(msg.id, {
          result: {
            protocolVersion: msg.params?.protocolVersion ?? PROTOCOL,
            capabilities: { tools: { listChanged: false } },
            serverInfo: { name: "discord", version: "0.1.0" },
          },
        });
      case "ping":
        return reply(msg.id, { result: {} });
      case "tools/list":
        return reply(msg.id, { result: { tools: [tool] } });
      case "tools/call": {
        if (msg.params?.name !== tool.name) return reply(msg.id, { error: { code: -32602, message: "unknown tool" } });
        const a = msg.params.arguments ?? {};
        if (typeof a.channel !== "string" || typeof a.text !== "string") {
          return reply(msg.id, { error: { code: -32602, message: "channel and text are required strings" } });
        }
        try {
          const where = await opts.send(a as SendArgs);
          return reply(msg.id, { result: { content: [{ type: "text", text: `sent to ${where}` }] } });
        } catch (err) {
          return reply(msg.id, {
            result: { isError: true, content: [{ type: "text", text: `send failed: ${(err as Error).message}` }] },
          });
        }
      }
      default:
        return reply(msg.id, { error: { code: -32601, message: `method not found: ${msg.method}` } });
    }
  }

  const expected = `Bearer ${opts.token}`;

  return Bun.serve({
    hostname: "127.0.0.1",
    port: opts.port,
    async fetch(req) {
      const url = new URL(req.url);
      if (url.pathname !== "/mcp") return new Response("not found", { status: 404 });
      if (req.headers.get("authorization") !== expected) return new Response("unauthorized", { status: 401 });
      if (req.method === "GET") return new Response(null, { status: 405, headers: { allow: "POST" } });
      if (req.method === "DELETE") return new Response(null, { status: 204 });
      if (req.method !== "POST") return new Response(null, { status: 405 });

      let body: Rpc | Rpc[];
      try {
        body = await req.json();
      } catch {
        return Response.json(reply(null, { error: { code: -32700, message: "parse error" } }), { status: 400 });
      }
      const batch = Array.isArray(body) ? body : [body];
      const requests = batch.filter((m) => m.id !== undefined && m.id !== null);
      const results = await Promise.all(requests.map(handle));
      // Notifications only (e.g. notifications/initialized): 202, no body.
      if (results.length === 0) return new Response(null, { status: 202 });
      return Response.json(Array.isArray(body) ? results : results[0]);
    },
  });
}
