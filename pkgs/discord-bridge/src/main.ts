import {
  AttachmentBuilder,
  ChannelType,
  Client,
  Events,
  GatewayIntentBits,
  Partials,
  type Message,
  type SendableChannels,
} from "discord.js";
import { mkdir } from "node:fs/promises";
import { basename, join } from "node:path";
import { startMcp, type SendArgs } from "./mcp";
import { OpenCode, replyFrom, type FileInput } from "./opencode";
import { Store } from "./store";

function env(name: string, fallback?: string): string {
  const v = process.env[name] ?? fallback;
  if (v === undefined || v === "") {
    console.error(`missing required environment variable ${name}`);
    process.exit(1);
  }
  return v;
}

const list = (s: string) =>
  s
    .split(",")
    .map((x) => x.trim())
    .filter(Boolean);

const token = env("DISCORD_BOT_TOKEN");
// Fail closed: an empty allowlist would otherwise accept nobody silently,
// which is safe, but it is almost certainly a misconfiguration.
const allowedUsers = new Set(list(env("DISCORD_ALLOWED_USERS")));
const allowedChannels = new Set(list(process.env.DISCORD_ALLOWED_CHANNELS ?? ""));
// Channels discord_send may post to, in addition to DMs with allowed users.
const sendChannels = new Set([...allowedChannels, ...list(process.env.DISCORD_SEND_CHANNELS ?? "")]);
const stateDir = env("STATE_DIRECTORY", process.cwd());
const opencode = new OpenCode(
  env("OPENCODE_URL", "http://127.0.0.1:4110"),
  env("OPENCODE_PASSWORD"),
  env("OPENCODE_DIRECTORY"),
  process.env.OPENCODE_AGENT || undefined,
);
const mcpPort = Number(env("DISCORD_MCP_PORT", "4111"));
const mcpToken = env("DISCORD_MCP_TOKEN");
const turnTimeoutMs = Number(process.env.TURN_TIMEOUT_SECONDS ?? "1800") * 1000;

const store = new Store(join(stateDir, "bridge.sqlite"));
const attachDir = join(stateDir, "attachments");
await mkdir(attachDir, { recursive: true, mode: 0o700 });

const client = new Client({
  intents: [
    GatewayIntentBits.Guilds,
    GatewayIntentBits.GuildMessages,
    GatewayIntentBits.MessageContent,
    GatewayIntentBits.DirectMessages,
  ],
  // DM channels are not cached until a message arrives.
  partials: [Partials.Channel],
});

// One turn at a time per conversation; later messages queue behind it.
const queues = new Map<string, Promise<void>>();
function enqueue(key: string, job: () => Promise<void>) {
  const prev = queues.get(key) ?? Promise.resolve();
  const next = prev.then(job, job).catch((err) => console.error(`[${key}]`, err));
  queues.set(key, next);
  next.finally(() => queues.get(key) === next && queues.delete(key));
}

function chunks(text: string, size = 1900): string[] {
  const out: string[] = [];
  let rest = text;
  while (rest.length > size) {
    let cut = rest.lastIndexOf("\n", size);
    if (cut < size / 2) cut = rest.lastIndexOf(" ", size);
    if (cut < size / 2) cut = size;
    out.push(rest.slice(0, cut));
    rest = rest.slice(cut).replace(/^\s+/, "");
  }
  if (rest) out.push(rest);
  return out;
}

async function post(channel: SendableChannels, text: string, files: string[] = []) {
  const parts = chunks(text || "(no text reply)");
  const attachments = files.map((f) => new AttachmentBuilder(f, { name: basename(f) }));
  for (let i = 0; i < parts.length; i++) {
    const last = i === parts.length - 1;
    await channel.send({
      content: parts[i],
      files: last ? attachments : [],
      allowedMentions: { parse: [] },
    });
  }
}

async function saveAttachments(msg: Message): Promise<FileInput[]> {
  const out: FileInput[] = [];
  for (const a of msg.attachments.values()) {
    if (a.size > 20 * 1024 * 1024) continue;
    const res = await fetch(a.url);
    if (!res.ok) continue;
    const path = join(attachDir, `${msg.id}-${basename(a.name).replace(/[^\w.\-]/g, "_")}`);
    await Bun.write(path, res);
    out.push({ uri: `file://${path}`, name: a.name });
  }
  return out;
}

function stripMention(text: string): string {
  const id = client.user!.id;
  return text.replace(new RegExp(`<@!?${id}>`, "g"), "").trim();
}

async function runTurn(conversation: SendableChannels, key: string, msg: Message, text: string) {
  let binding = store.get(key);
  if (!binding) {
    const where =
      msg.channel.type === ChannelType.DM ? `DM ${msg.author.username}` : `#${"name" in msg.channel ? msg.channel.name : key}`;
    const session = await opencode.createSession(`Discord: ${where}`.slice(0, 100), {
      discord: { conversation: key, guild: msg.guildId, user: msg.author.id },
    });
    store.bind(key, session);
    binding = { session, cursor: null };
  }

  const files = await saveAttachments(msg);
  const context =
    `[Discord ${msg.channel.type === ChannelType.DM ? "DM" : "thread"} ${key}, ` +
    `from ${msg.author.username} (${msg.author.id})]\n`;

  const typing = setInterval(() => conversation.sendTyping().catch(() => {}), 8000);
  conversation.sendTyping().catch(() => {});
  try {
    await opencode.prompt(binding.session, context + text, files);
    const deadline = Date.now() + turnTimeoutMs;
    while (!(await opencode.waitIdle(binding.session, 60_000))) {
      const rejected = await opencode.rejectPendingPermissions(binding.session);
      if (rejected.length) console.warn(`[${key}] rejected permission requests: ${rejected.join("; ")}`);
      if (Date.now() > deadline) {
        await opencode.interrupt(binding.session);
        await opencode.waitIdle(binding.session, 30_000);
        break;
      }
    }
    const messages = await opencode.messagesSince(binding.session, binding.cursor);
    const last = messages.at(-1)?.id ?? (await opencode.latestMessageId(binding.session));
    if (last) store.setCursor(key, last);
    await post(conversation, replyFrom(messages));
  } finally {
    clearInterval(typing);
  }
}

client.on(Events.MessageCreate, async (msg) => {
  try {
    if (msg.author.bot || !client.user) return;
    if (!allowedUsers.has(msg.author.id)) return;

    const ch = msg.channel;
    const isDM = ch.type === ChannelType.DM;
    const inThread = ch.isThread();
    const parentId = inThread ? ch.parentId : ch.id;
    const mentioned = msg.mentions.users.has(client.user.id);

    if (!isDM) {
      if (!parentId || !allowedChannels.has(parentId)) return;
      // Threads the bridge already owns continue without a mention; anything
      // else in a guild channel needs one, as with Hermes.
      if (!(inThread && store.get(ch.id)) && !mentioned) return;
    }

    const text = stripMention(msg.content);

    if (text === "!abort" || text === "!new") {
      const key = ch.id;
      const b = store.get(key);
      if (b && text === "!abort") await opencode.interrupt(b.session).catch(() => {});
      if (text === "!new") store.unbind(key);
      await msg.react(text === "!abort" ? "⏹️" : "🆕");
      return;
    }
    if (!text && msg.attachments.size === 0) return;

    // A mention in the parent channel starts a new thread (one session each).
    let target: SendableChannels;
    if (!isDM && !inThread) {
      target = await msg.startThread({
        name: (text || "attachment").replace(/\s+/g, " ").slice(0, 90) || "conversation",
        autoArchiveDuration: 1440,
      });
    } else {
      target = ch as SendableChannels;
    }

    enqueue(target.id, () =>
      runTurn(target, target.id, msg, text).catch(async (err) => {
        console.error(`[${target.id}]`, err);
        await post(target, `⚠️ Bridge error: ${(err as Error).message.slice(0, 500)}`).catch(() => {});
      }),
    );
  } catch (err) {
    console.error("messageCreate", err);
  }
});

async function send(args: SendArgs): Promise<string> {
  const channel = await client.channels.fetch(args.channel);
  if (!channel) throw new Error(`unknown channel ${args.channel}`);
  const dmOk = channel.type === ChannelType.DM && allowedUsers.has(channel.recipientId);
  if (!dmOk && !sendChannels.has(channel.id)) throw new Error(`channel ${args.channel} is not in the send allowlist`);

  let target = channel;
  if (args.thread) {
    const thread = await client.channels.fetch(args.thread);
    if (!thread?.isThread() || thread.parentId !== channel.id) {
      throw new Error(`thread ${args.thread} is not a thread of ${args.channel}`);
    }
    if (thread.archived) await thread.setArchived(false);
    target = thread;
  }
  if (!target.isSendable()) throw new Error(`cannot send to ${target.id}`);

  const files = (args.files ?? []).slice(0, 10);
  for (const f of files) {
    if (!f.startsWith("/")) throw new Error(`file path must be absolute: ${f}`);
    const st = Bun.file(f);
    if (!(await st.exists())) throw new Error(`no such file: ${f}`);
    if (st.size > 25 * 1024 * 1024) throw new Error(`file too large: ${f}`);
  }
  await post(target, args.text, files);
  return args.thread ? `${args.channel}/${args.thread}` : args.channel;
}

// A DM channel ID is only known after Discord creates it. Allowlisted users'
// user IDs are accepted as `channel` too and resolved to their DM channel.
async function sendResolvingUsers(args: SendArgs): Promise<string> {
  if (allowedUsers.has(args.channel)) {
    const user = await client.users.fetch(args.channel);
    const dm = await user.createDM();
    return send({ ...args, channel: dm.id });
  }
  return send(args);
}

client.once(Events.ClientReady, (c) => {
  console.log(`discord connected as ${c.user.tag}`);
  startMcp({ port: mcpPort, token: mcpToken, send: sendResolvingUsers });
  console.log(`discord_send MCP listening on 127.0.0.1:${mcpPort}/mcp`);
});

for (const sig of ["SIGTERM", "SIGINT"] as const) {
  process.on(sig, () => {
    client.destroy().finally(() => process.exit(0));
  });
}

await client.login(token);
