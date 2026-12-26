// Extracts the web UI archive that release builds of the opencode CLI embed
// (see packages/cli/src/app-archive.ts upstream): a little-endian u32 length
// of a JSON index of [offset, length] per asset, then the brotli-compressed
// asset bodies. The archive is located by its index, which maps index.html.
//
// usage: bun extract.ts <opencode-binary> <out-dir>
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, normalize } from "node:path";
import { brotliDecompressSync } from "node:zlib";

const [binary, out] = process.argv.slice(2);
if (!binary || !out) throw new Error("usage: extract.ts <opencode-binary> <out-dir>");

const buf = readFileSync(binary);
const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
const marker = Buffer.from('{"');
const decoder = new TextDecoder();

function tryIndex(at: number): Record<string, [number, number]> | null {
  if (at < 4) return null;
  const len = view.getUint32(at - 4, true);
  if (len < 16 || len > 4_000_000 || at + len > buf.length) return null;
  try {
    const idx = JSON.parse(decoder.decode(buf.subarray(at, at + len)));
    return idx && typeof idx === "object" && Array.isArray(idx["index.html"]) ? idx : null;
  } catch {
    return null;
  }
}

let start = -1;
let index: Record<string, [number, number]> | null = null;
for (let at = buf.indexOf(marker); at !== -1; at = buf.indexOf(marker, at + 1)) {
  index = tryIndex(at);
  if (index) {
    start = at;
    break;
  }
}
if (!index) throw new Error("no embedded web UI archive found");

const body = start + view.getUint32(start - 4, true);
let count = 0;
for (const [key, [offset, size]] of Object.entries(index)) {
  const rel = normalize(key);
  if (rel.startsWith("..") || rel.startsWith("/")) throw new Error(`unsafe asset path ${key}`);
  const path = join(out, rel);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, brotliDecompressSync(buf.subarray(body + offset, body + offset + size)));
  count++;
}
for (const required of ["index.html", "boot.js", "app.js", "app_bg.wasm"]) {
  if (!(required in index)) throw new Error(`archive is missing ${required}`);
}
console.log(`extracted ${count} assets`);
