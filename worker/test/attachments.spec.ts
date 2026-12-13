import { SELF } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { newSession } from "./session-helper";

const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
async function setup() {
 const session = await newSession();
 const headers = { authorization: `Bearer ${session.access}`, "content-type": "application/json" };
 const response = await SELF.fetch("https://example.com/api/v1/todos", { method: "POST", headers, body: JSON.stringify({ title: "attachment test" }) });
 const { data } = await response.json() as { data: { id: string } };
 return { ...session, todo: data.id };
}
function request(access: string, path: string, init: RequestInit = {}) {
 const headers = new Headers(init.headers); headers.set("authorization", `Bearer ${access}`);
 return SELF.fetch(`https://example.com/api/v1/todos${path}`, { ...init, headers });
}
function form(bytes: Uint8Array, filename = "picture.png", type = "image/png") {
 const data = new FormData(); data.append("file", new File([bytes], filename, { type })); return data;
}
describe("attachment API", () => {
 it("uploads, lists, downloads and deletes a private attachment", async () => {
  const a = await setup(); const b = await setup();
  const upload = await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) });
  expect(upload.status).toBe(201);
  const { data } = await upload.json() as { data: { id: string; filename: string } };
  expect(data.filename).toBe("picture.png");
  expect(JSON.stringify(data)).not.toContain("object_key");
  const path = `/${a.todo}/attachments/${data.id}`;
  expect((await request(b.access, path)).status).toBe(404);
  const list = await request(a.access, `/${a.todo}/attachments`);
  expect((await list.json() as { data: unknown[] }).data).toHaveLength(1);
  const download = await request(a.access, path);
  expect(download.status).toBe(200);
  expect(download.headers.get("x-content-type-options")).toBe("nosniff");
  expect(new Uint8Array(await download.arrayBuffer())).toEqual(png);
  expect((await request(a.access, path, { method: "DELETE" })).status).toBe(204);
  expect((await request(a.access, path)).status).toBe(404);
 });
 it("rejects invalid file signatures and an extra multipart field", async () => {
  const a = await setup();
  expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(new Uint8Array([1])) })).status).toBe(400);
  const body = form(png); body.append("other", "x");
  expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body })).status).toBe(400);
 });
});

describe("attachment lifecycle", () => {
 it("enforces three slots and keeps cleanup records when a todo is deleted", async () => {
  const a = await setup();
  for (let i = 0; i < 3; i++) expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) })).status).toBe(201);
  expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) })).status).toBe(409);
  expect((await request(a.access, `/${a.todo}`, { method: "DELETE" })).status).toBe(204);
  const rows = await env.DB.prepare("SELECT state, object_key FROM attachments WHERE todo_id = ?").bind(a.todo).all<{ state: string; object_key: string }>();
  expect(rows.results).toHaveLength(3);
  expect(rows.results.every(row => row.state === "deleting")).toBe(true);
  const { cleanupAttachments } = await import("../src/attachments");
  await cleanupAttachments(env.DB, env.FILES!);
  for (const row of rows.results) expect(await env.FILES!.get(row.object_key)).toBeNull();
  const row = rows.results[0];
  await env.FILES!.put(row.object_key, png); // A delayed upload after the first sweep.
  await env.DB.prepare("UPDATE attachments SET cleanup_after = NULL WHERE object_key = ?").bind(row.object_key).run();
  await cleanupAttachments(env.DB, env.FILES!);
  expect(await env.FILES!.get(row.object_key)).toBeNull();
  expect(await env.DB.prepare("SELECT id FROM attachments WHERE object_key = ?").bind(row.object_key).first()).not.toBeNull();
 });
 it("rejects an oversized file and unsafe name", async () => {
  const a = await setup();
  expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(new Uint8Array(5 * 1024 * 1024 + 1)) })).status).toBe(413);
  expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png, "bad\\name.png") })).status).toBe(400);
 });
});

it("retains and reschedules cleanup after an R2 failure", async () => {
 const a = await setup();
 const upload = await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) });
 const { data } = await upload.json() as { data: { id: string } };
 await env.DB.prepare("UPDATE attachments SET state = 'deleting', cleanup_after = NULL WHERE id = ?").bind(data.id).run();
 const { cleanupAttachments } = await import("../src/attachments");
 const broken = { delete: async () => { throw new Error("injected failure"); } } as unknown as R2Bucket;
 await cleanupAttachments(env.DB, broken);
 const row = await env.DB.prepare("SELECT state, cleanup_after FROM attachments WHERE id = ?").bind(data.id).first<{ state: string; cleanup_after: string }>();
 expect(row?.state).toBe("deleting");
 expect(Date.parse(row!.cleanup_after)).toBeGreaterThan(Date.now());
 await env.DB.prepare("UPDATE attachments SET cleanup_after = NULL WHERE id = ?").bind(data.id).run();
 await cleanupAttachments(env.DB, env.FILES!);
});

it("expires abandoned reservations and recovers a slot", async () => {
 const a = await setup();
 const { reserveAttachment, cleanupAttachments } = await import("../src/attachments");
 const old = new Date(Date.now() - 3600_000).toISOString();
 const ids = Array.from({length: 3}, () => crypto.randomUUID());
 for (const id of ids) {
  expect(await reserveAttachment(env.DB, { id, todoId: a.todo, userId: a.user, objectKey: crypto.randomUUID(), filename: "a.pdf", contentType: "application/pdf", size: 5, createdAt: old, expiresAt: old })).toBe(true);
 }
 expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) })).status).toBe(409);
 await cleanupAttachments(env.DB, env.FILES!);
 expect((await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) })).status).toBe(201);
});

it("never exposes an absent backing object or access from another todo", async () => {
 const a = await setup(); const other = await setup();
 const upload = await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) });
 const { data } = await upload.json() as { data: { id: string } };
 const row = await env.DB.prepare("SELECT object_key FROM attachments WHERE id = ?").bind(data.id).first<{object_key: string}>();
 expect((await request(other.access, `/${other.todo}/attachments/${data.id}`)).status).toBe(404);
 await env.FILES!.delete(row!.object_key);
 expect((await request(a.access, `/${a.todo}/attachments/${data.id}`)).status).toBe(404);
});

it("removes a cleanup record after the bounded retry window and a successful sweep", async () => {
 const a = await setup();
 const upload = await request(a.access, `/${a.todo}/attachments`, { method: "POST", body: form(png) });
 const { data } = await upload.json() as { data: { id: string } };
 await request(a.access, `/${a.todo}/attachments/${data.id}`, { method: "DELETE" });
 await env.DB.prepare("UPDATE attachments SET cleanup_after = NULL, delete_after = ? WHERE id = ?").bind(new Date(Date.now() - 1000).toISOString(), data.id).run();
 const { cleanupAttachments } = await import("../src/attachments");
 await cleanupAttachments(env.DB, env.FILES!);
 expect(await env.DB.prepare("SELECT id FROM attachments WHERE id = ?").bind(data.id).first()).toBeNull();
});

it('retains a pending key when R2 succeeds but the ready update fails', async () => {
 const a = await setup();
 const { createApp } = await import('../src/index');
 const db = { prepare(sql: string) {
  const statement = env.DB.prepare(sql);
  if (sql.startsWith("UPDATE attachments SET state = 'ready'")) return { bind: () => ({ run: async () => { throw new Error('injected D1 failure'); } }) };
  return statement;
 } } as unknown as D1Database;
 const headers = new Headers({ authorization: `Bearer ${a.access}` });
 const res = await createApp().fetch(new Request(`https://example.com/api/v1/todos/${a.todo}/attachments`, { method: 'POST', headers, body: form(png) }), { ...env, DB: db } as never);
 expect(res.status).toBe(500);
 const row = await env.DB.prepare("SELECT id, state, object_key FROM attachments WHERE todo_id = ?").bind(a.todo).first<{id: string; state: string; object_key: string}>();
 expect(row?.state).toBe('pending');
 expect(await env.FILES!.get(row!.object_key)).not.toBeNull();
 await env.DB.prepare("UPDATE attachments SET expires_at = ? WHERE id = ?").bind('2000-01-01T00:00:00.000Z', row!.id).run();
 const { cleanupAttachments } = await import('../src/attachments');
 await cleanupAttachments(env.DB, env.FILES!);
 expect(await env.FILES!.get(row!.object_key)).toBeNull();
});

it('does not publish an upload after its todo is deleted while R2 write is delayed', async () => {
 const a = await setup();
 const { createApp } = await import('../src/index');
 let started!: () => void; let release!: () => void;
 const entered = new Promise<void>(resolve => { started = resolve; });
 const barrier = new Promise<void>(resolve => { release = resolve; });
 const bucket = { put: async (key: string, bytes: Uint8Array) => { started(); await barrier; return env.FILES!.put(key, bytes); }, delete: (key: string) => env.FILES!.delete(key) } as unknown as R2Bucket;
 const upload = createApp().fetch(new Request(`https://example.com/api/v1/todos/${a.todo}/attachments`, { method: 'POST', headers: { authorization: `Bearer ${a.access}` }, body: form(png) }), { ...env, FILES: bucket } as never);
 await entered;
 expect((await request(a.access, `/${a.todo}`, { method: 'DELETE' })).status).toBe(204);
 release();
 expect((await upload).status).toBe(404);
 const row = await env.DB.prepare('SELECT state, object_key FROM attachments WHERE todo_id = ?').bind(a.todo).first<{state: string; object_key: string}>();
 expect(row?.state).toBe('deleting');
 expect(await env.FILES!.get(row!.object_key)).toBeNull();
});

it('does not publish an upload claimed by expired-pending cleanup', async () => {
 const a = await setup();
 const { createApp } = await import('../src/index');
 const { cleanupAttachments } = await import('../src/attachments');
 let started!: () => void; let release!: () => void;
 const entered = new Promise<void>(resolve => { started = resolve; });
 const barrier = new Promise<void>(resolve => { release = resolve; });
 const bucket = { put: async (key: string, bytes: Uint8Array) => { started(); await barrier; return env.FILES!.put(key, bytes); }, delete: (key: string) => env.FILES!.delete(key) } as unknown as R2Bucket;
 const upload = createApp().fetch(new Request(`https://example.com/api/v1/todos/${a.todo}/attachments`, { method: 'POST', headers: { authorization: `Bearer ${a.access}` }, body: form(png) }), { ...env, FILES: bucket } as never);
 await entered;
 await env.DB.prepare("UPDATE attachments SET expires_at = ? WHERE todo_id = ?").bind('2000-01-01T00:00:00.000Z', a.todo).run();
 await cleanupAttachments(env.DB, env.FILES!);
 release();
 expect((await upload).status).toBe(404);
 const row = await env.DB.prepare('SELECT state, object_key FROM attachments WHERE todo_id = ?').bind(a.todo).first<{state: string; object_key: string}>();
 expect(row?.state).toBe('deleting');
 expect(await env.FILES!.get(row!.object_key)).toBeNull();
});
