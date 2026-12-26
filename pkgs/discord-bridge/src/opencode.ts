// Minimal client for the OpenCode V2 server API. Only the routes the bridge
// needs: create a session, prompt it, wait for it to go idle, read its
// messages, and handle a stuck permission request.

type Message = {
  id: string;
  type: string;
  outcome?: "succeeded" | "failed" | "interrupted";
  error?: { message?: string };
  content?: { type: string; text?: string }[];
};

export type FileInput = { uri: string; name?: string };

export class OpenCode {
  private auth: string;

  constructor(
    private base: string,
    password: string,
    private directory: string,
    private agent?: string,
  ) {
    this.auth = "Basic " + btoa(`opencode:${password}`);
  }

  private async req<T>(method: string, path: string, body?: unknown, signal?: AbortSignal): Promise<T> {
    const res = await fetch(this.base + path, {
      method,
      headers: {
        authorization: this.auth,
        ...(body === undefined ? {} : { "content-type": "application/json" }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal,
    });
    if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${(await res.text()).slice(0, 500)}`);
    const text = await res.text();
    return (text ? JSON.parse(text) : undefined) as T;
  }

  async createSession(title: string, metadata: Record<string, unknown>): Promise<string> {
    const res = await this.req<{ data: { id: string } }>("POST", "/api/session", {
      title,
      metadata,
      location: { directory: this.directory },
      ...(this.agent ? { agent: this.agent } : {}),
    });
    return res.data.id;
  }

  async prompt(session: string, text: string, files: FileInput[]): Promise<void> {
    await this.req("POST", `/api/session/${session}/prompt`, files.length ? { text, files } : { text });
  }

  async interrupt(session: string): Promise<void> {
    await this.req("POST", `/api/session/${session}/interrupt`);
  }

  // Resolves when the session is idle. Returns false if `ms` elapses first so
  // the caller can check for stuck permission requests and keep waiting.
  async waitIdle(session: string, ms: number): Promise<boolean> {
    try {
      await this.req("POST", `/api/experimental/session/${session}/wait`, undefined, AbortSignal.timeout(ms));
      return true;
    } catch (err) {
      if (err instanceof DOMException && (err.name === "TimeoutError" || err.name === "AbortError")) return false;
      throw err;
    }
  }

  // The bot agent is configured never to ask. If a request still appears,
  // reject it rather than leave the session hanging with nobody to answer.
  async rejectPendingPermissions(session: string): Promise<string[]> {
    const res = await this.req<{ data: { id: string; action: string; resources: string[] }[] }>(
      "GET",
      `/api/session/${session}/permission`,
    );
    for (const p of res.data) {
      await this.req("POST", `/api/session/${session}/permission/${p.id}/reply`, {
        decision: "reject",
        message: "Unattended Discord session: nobody can approve this. Continue without it.",
      });
    }
    return res.data.map((p) => `${p.action} ${p.resources.join(", ")}`);
  }

  // Messages newer than `cursor`, oldest first. A null cursor returns the
  // whole (short) history of a new session.
  async messagesSince(session: string, cursor: string | null): Promise<Message[]> {
    const out: Message[] = [];
    let page: string | null | undefined;
    for (let i = 0; i < 10; i++) {
      // The cursor carries the order; the API rejects both together.
      const q = new URLSearchParams({ limit: "50" });
      if (page) q.set("cursor", page);
      else q.set("order", "desc");
      const res = await this.req<{ data: Message[]; cursor: { next?: string | null } }>(
        "GET",
        `/api/session/${session}/message?${q}`,
      );
      for (const m of res.data) {
        if (m.id === cursor) return out.reverse();
        out.push(m);
      }
      // `next` is set even on a short last page, so stop on a short page too.
      page = res.cursor.next;
      if (!page || res.data.length < 50) break;
    }
    return out.reverse();
  }

  async latestMessageId(session: string): Promise<string | null> {
    const res = await this.req<{ data: Message[] }>("GET", `/api/session/${session}/message?order=desc&limit=1`);
    return res.data[0]?.id ?? null;
  }
}

// The reply posted to Discord: the last assistant text of the turn, plus the
// error if the turn failed. Intermediate narration between tool calls is
// dropped, matching Hermes's tool_progress = off.
export function replyFrom(messages: Message[]): string {
  let text = "";
  let failure = "";
  for (const m of messages) {
    if (m.type === "assistant") {
      const t = (m.content ?? [])
        .filter((c) => c.type === "text" && c.text)
        .map((c) => c.text!.trim())
        .join("\n\n")
        .trim();
      if (t) text = t;
    } else if (m.type === "idle") {
      failure = m.outcome === "failed" ? `⚠️ Run failed: ${m.error?.message ?? "unknown error"}` : "";
      if (m.outcome === "interrupted") failure = "⏹️ Interrupted.";
    }
  }
  return [text, failure].filter(Boolean).join("\n\n");
}
