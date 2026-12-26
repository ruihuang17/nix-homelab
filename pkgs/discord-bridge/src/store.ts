import { Database } from "bun:sqlite";

// Maps a Discord conversation (thread or DM channel) to an OpenCode session,
// with the ID of the last message already relayed back.
export class Store {
  private db: Database;

  constructor(path: string) {
    this.db = new Database(path, { create: true });
    this.db.exec("PRAGMA journal_mode = WAL");
    this.db.exec(`CREATE TABLE IF NOT EXISTS binding (
      conversation TEXT PRIMARY KEY,
      session TEXT NOT NULL,
      cursor TEXT
    )`);
  }

  get(conversation: string): { session: string; cursor: string | null } | null {
    return this.db
      .query<{ session: string; cursor: string | null }, [string]>(
        "SELECT session, cursor FROM binding WHERE conversation = ?",
      )
      .get(conversation);
  }

  bind(conversation: string, session: string): void {
    this.db
      .query("INSERT OR REPLACE INTO binding (conversation, session, cursor) VALUES (?, ?, NULL)")
      .run(conversation, session);
  }

  setCursor(conversation: string, cursor: string): void {
    this.db.query("UPDATE binding SET cursor = ? WHERE conversation = ?").run(cursor, conversation);
  }

  unbind(conversation: string): void {
    this.db.query("DELETE FROM binding WHERE conversation = ?").run(conversation);
  }
}
