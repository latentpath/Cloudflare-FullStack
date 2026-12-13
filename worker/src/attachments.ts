export type AttachmentReservation = {
	id: string;
	todoId: string;
	userId: string;
	objectKey: string;
	filename: string;
	contentType: "image/jpeg" | "image/png" | "application/pdf";
	size: number;
	createdAt: string;
	expiresAt: string;
};

/** Atomically reserve a slot only while the owned todo exists. */
export async function reserveAttachment(db: D1Database, reservation: AttachmentReservation): Promise<boolean> {
	const result = await db.prepare(`INSERT INTO attachments
		(id, todo_id, user_id, object_key, filename, content_type, size, state, created_at, expires_at)
		SELECT ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?
		WHERE EXISTS (SELECT 1 FROM todos WHERE id = ? AND user_id = ?)
		AND (SELECT count(*) FROM attachments WHERE todo_id = ? AND state IN ('pending', 'ready')) < 3`)
		.bind(reservation.id, reservation.todoId, reservation.userId, reservation.objectKey,
			reservation.filename, reservation.contentType, reservation.size, reservation.createdAt,
			reservation.expiresAt, reservation.todoId, reservation.userId, reservation.todoId).run();
	return result.meta.changes === 1;
}

import { Hono } from "hono";
import { z } from "zod";
import type { AuthEnv } from "./auth";

const MAX_FILE = 5 * 1024 * 1024;
const MAX_REQUEST = MAX_FILE + 16 * 1024;
const bad = { error: { code: "VALIDATION_ERROR", message: "Invalid request" } } as const;
const missing = { error: { code: "NOT_FOUND", message: "Not found" } } as const;
const tooLarge = { error: { code: "PAYLOAD_TOO_LARGE", message: "Payload too large" } } as const;
const conflict = { error: { code: "CONFLICT", message: "Attachment limit reached" } } as const;
const idSchema = z.uuid();
type Row = { id: string; filename: string; content_type: string; size: number; created_at: string; object_key: string };

async function boundedBody(request: Request): Promise<Uint8Array | null> {
 if (Number(request.headers.get("content-length")) > MAX_REQUEST) return null;
 const reader = request.body?.getReader();
 if (!reader) return new Uint8Array();
 const chunks: Uint8Array[] = []; let size = 0;
 while (true) {
  const part = await reader.read(); if (part.done) break;
  size += part.value.byteLength;
  if (size > MAX_REQUEST) { await reader.cancel(); return null; }
  chunks.push(part.value);
 }
 const data = new Uint8Array(size); let offset = 0;
 for (const chunk of chunks) { data.set(chunk, offset); offset += chunk.length; }
 return data;
}
function validFile(name: string, type: string, bytes: Uint8Array): boolean {
 if (!name || Array.from(name).length > 255 || /[\x00-\x1f\x7f-\x9f/\\]/.test(name)) return false;
 const is = (...prefix: number[]) => prefix.every((value, i) => bytes[i] === value);
 if (type === "image/jpeg") return /\.jpe?g$/i.test(name) && is(0xff, 0xd8, 0xff);
 if (type === "image/png") return /\.png$/i.test(name) && is(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a);
 if (type === "application/pdf") return /\.pdf$/i.test(name) && is(0x25, 0x50, 0x44, 0x46, 0x2d);
 return false;
}
async function owned(db: D1Database, todo: string, user: string): Promise<boolean> {
 return !!await db.prepare("SELECT 1 FROM todos WHERE id = ? AND user_id = ?").bind(todo, user).first();
}
async function removeObject(db: D1Database, bucket: R2Bucket, id: string, key: string): Promise<void> {
 try {
  // Rotate before attempting deletion so a failing object cannot starve the queue.
  // Retain tombstones for a bounded retry window to catch late uploads.
  await db.prepare("UPDATE attachments SET cleanup_after = ? WHERE id = ? AND state = 'deleting'")
   .bind(new Date(Date.now() + 3600_000).toISOString(), id).run();
  await bucket.delete(key);
  await db.prepare("DELETE FROM attachments WHERE id = ? AND state = 'deleting' AND delete_after <= ?")
   .bind(id, new Date().toISOString()).run();
 } catch (error) { console.error("Attachment cleanup failed"); throw error; }
}
export async function cleanupAttachments(db: D1Database, bucket: R2Bucket): Promise<void> {
 const now = new Date().toISOString();
 await db.prepare("UPDATE attachments SET state = 'deleting', cleanup_after = ?, delete_after = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+1 day') WHERE id IN (SELECT id FROM attachments WHERE state = 'pending' AND expires_at <= ? LIMIT 100) AND state = 'pending' AND expires_at <= ?")
  .bind(now, now, now).run();
 const rows = await db.prepare("SELECT id, object_key FROM attachments WHERE state = 'deleting' AND (cleanup_after IS NULL OR cleanup_after <= ?) ORDER BY cleanup_after LIMIT 20")
  .bind(now).all<{ id: string; object_key: string }>();
 for (const row of rows.results) {
  try { await removeObject(db, bucket, row.id, row.object_key); }
  catch { /* retain the tombstone for the next run */ }
 }
}
export const attachments = new Hono<AuthEnv>();
attachments.use("*", async (c, next) => {
 if (!idSchema.safeParse(c.req.param("todoId")!).success || (c.req.param("attachmentId") && !idSchema.safeParse(c.req.param("attachmentId")).success)) return c.json(bad, 400);
 if (!await owned(c.env.DB, c.req.param("todoId")!, c.get("userId"))) return c.json(missing, 404);
 await next();
});
attachments.post("/", async c => {
 if (!/^multipart\/form-data\s*;/i.test(c.req.header("content-type") ?? "")) return c.json(bad, 400);
 const bytes = await boundedBody(c.req.raw); if (!bytes) return c.json(tooLarge, 413);
 let data: FormData;
 try { data = await new Response(bytes, { headers: { "content-type": c.req.header("content-type")! } }).formData(); }
 catch { return c.json(bad, 400); }
 const entries = Array.from(data.entries());
 if (entries.length !== 1 || entries[0][0] !== "file" || typeof entries[0][1] === "string") return c.json(bad, 400);
 const file = entries[0][1] as File;
 if (file.size > MAX_FILE) return c.json(tooLarge, 413);
 const body = new Uint8Array(await file.arrayBuffer());
 if (!body.length || !validFile(file.name, file.type, body)) return c.json(bad, 400);
 const id = crypto.randomUUID(); const key = crypto.randomUUID(); const now = new Date().toISOString();
 const reserved = await reserveAttachment(c.env.DB, { id, todoId: c.req.param("todoId")!, userId: c.get("userId"), objectKey: key, filename: file.name, contentType: file.type as AttachmentReservation["contentType"], size: body.length, createdAt: now, expiresAt: new Date(Date.now() + 15 * 60_000).toISOString() });
 if (!reserved) return await owned(c.env.DB, c.req.param("todoId")!, c.get("userId")) ? c.json(conflict, 409) : c.json(missing, 404);
 await c.env.FILES.put(key, body);
 const result = await c.env.DB.prepare("UPDATE attachments SET state = 'ready' WHERE id = ? AND state = 'pending' AND expires_at > ? AND EXISTS (SELECT 1 FROM todos WHERE id = attachments.todo_id AND user_id = attachments.user_id)").bind(id, new Date().toISOString()).run();
 if (!result.meta.changes) {
  await c.env.DB.prepare("UPDATE attachments SET state = 'deleting', delete_after = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+1 day') WHERE id = ? AND state = 'pending'").bind(id).run();
  await removeObject(c.env.DB, c.env.FILES, id, key);
  return c.json(missing, 404);
 }
 return c.json({ data: { id, filename: file.name, content_type: file.type, size: body.length, created_at: now } }, 201);
});
attachments.get("/", async c => {
 const rows = await c.env.DB.prepare("SELECT id, filename, content_type, size, created_at FROM attachments WHERE todo_id = ? AND user_id = ? AND state = 'ready' ORDER BY created_at, id").bind(c.req.param("todoId")!, c.get("userId")).all();
 return c.json({ data: rows.results });
});
attachments.get("/:attachmentId", async c => {
 const row = await c.env.DB.prepare("SELECT id, filename, content_type, size, created_at, object_key FROM attachments WHERE id = ? AND todo_id = ? AND user_id = ? AND state = 'ready'").bind(c.req.param("attachmentId"), c.req.param("todoId")!, c.get("userId")).first<Row>();
 if (!row) return c.json(missing, 404);
 const object = await c.env.FILES.get(row.object_key); if (!object) return c.json(missing, 404);
 return new Response(object.body, { headers: { "Content-Type": row.content_type, "Content-Disposition": `attachment; filename="download"; filename*=UTF-8''${encodeURIComponent(row.filename).replace(/['()*]/g, ch => '%' + ch.charCodeAt(0).toString(16).toUpperCase())}`, "X-Content-Type-Options": "nosniff", "Cache-Control": "private, no-store" } });
});
attachments.delete("/:attachmentId", async c => {
 const row = await c.env.DB.prepare("UPDATE attachments SET state = 'deleting', cleanup_after = NULL, delete_after = COALESCE(delete_after, strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+1 day')) WHERE id = ? AND todo_id = ? AND user_id = ? AND state IN ('ready', 'deleting') RETURNING id, object_key").bind(c.req.param("attachmentId"), c.req.param("todoId")!, c.get("userId")).first<{ id: string; object_key: string }>();
 if (!row) return c.json(missing, 404);
 await removeObject(c.env.DB, c.env.FILES, row.id, row.object_key);
 return c.body(null, 204);
});
