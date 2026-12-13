import { Hono, type Context } from "hono";
import { z } from "zod";
import type { Bindings } from "./index";

export type AuthEnv = { Bindings: Bindings; Variables: { userId: string; sessionId: string } };
const unauthorized = { error: { code: "UNAUTHORIZED", message: "Unauthorized" } } as const;
const invalid = { error: { code: "VALIDATION_ERROR", message: "Invalid request" } } as const;
const tokenSchema = z.string().regex(/^[A-Za-z0-9_-]{43}$/);
const empty = z.object({}).strict();
const refreshBody = z.object({ refresh_token: tokenSchema }).strict();

function token(): string {
	return btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32)))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
async function hash(value: string): Promise<string> {
	const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
	return Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, "0")).join("");
}
async function body(c: Context<AuthEnv>): Promise<unknown> {
	if (Number(c.req.header("content-length")) > 1024) return null;
	const reader = c.req.raw.body?.getReader();
	if (!reader) return null;
	let size = 0;
	const chunks: Uint8Array[] = [];
	while (true) {
		const part = await reader.read();
		if (part.done) break;
		size += part.value.length;
		if (size > 1024) { await reader.cancel(); return null; }
		chunks.push(part.value);
	}
	const bytes = new Uint8Array(size); let offset = 0;
	for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
	try { return JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)); } catch { return null; }
}
async function credentials() {
	const access = token(); const refresh = token();
	return { access, refresh, accessHash: await hash(access), refreshHash: await hash(refresh), expires: new Date(Date.now() + 900_000).toISOString() };
}
function response(c: Context<AuthEnv>, value: Awaited<ReturnType<typeof credentials>>, status: 200 | 201) {
	c.header("Cache-Control", "no-store");
	return c.json({ data: { access_token: value.access, refresh_token: value.refresh, expires_in: 900 } }, status);
}
export async function authenticate(c: Context<AuthEnv>, next: () => Promise<void>) {
	const match = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(c.req.header("Authorization") ?? "");
	if (!match) return c.json(unauthorized, 401);
	const row = await c.env.DB.prepare("SELECT id, user_id FROM sessions WHERE access_token_hash = ? AND revoked_at IS NULL AND access_expires_at > ?")
		.bind(await hash(match[1]), new Date().toISOString()).first<{ id: string; user_id: string }>();
	if (!row) return c.json(unauthorized, 401);
	c.set("userId", row.user_id); c.set("sessionId", row.id);
	await next();
}
export const auth = new Hono<AuthEnv>();
auth.use("*", async (c, next) => { c.header("Cache-Control", "no-store"); await next(); });
auth.post("/anonymous", async c => {
	if (!empty.safeParse(await body(c)).success) return c.json(invalid, 400);
	const ip = c.req.header("CF-Connecting-IP");
	if (!ip || !c.env.REGISTRATION_LIMITER) return c.json({ error: { code: "SERVICE_UNAVAILABLE", message: "Service unavailable" } }, 503);
	const limit = await c.env.REGISTRATION_LIMITER.limit({ key: ip });
	if (!limit.success) { c.header("Retry-After", "60"); return c.json({ error: { code: "RATE_LIMITED", message: "Too many requests" } }, 429); }
	const value = await credentials(); const userId = crypto.randomUUID();
	await c.env.DB.batch([
		c.env.DB.prepare("INSERT INTO users (id) VALUES (?)").bind(userId),
		c.env.DB.prepare("INSERT INTO sessions (id, user_id, access_token_hash, refresh_token_hash, access_expires_at) VALUES (?, ?, ?, ?, ?)").bind(crypto.randomUUID(), userId, value.accessHash, value.refreshHash, value.expires),
	]);
	return response(c, value, 201);
});
auth.post("/refresh", async c => {
	const parsed = refreshBody.safeParse(await body(c));
	if (!parsed.success) return c.json(invalid, 400);
	const value = await credentials();
	const row = await c.env.DB.prepare("UPDATE sessions SET access_token_hash = ?, refresh_token_hash = ?, access_expires_at = ? WHERE refresh_token_hash = ? AND revoked_at IS NULL RETURNING id")
		.bind(value.accessHash, value.refreshHash, value.expires, await hash(parsed.data.refresh_token)).first();
	if (!row) return c.json(unauthorized, 401);
	return response(c, value, 200);
});
auth.post("/revoke", authenticate, async c => {
	if (!empty.safeParse(await body(c)).success) return c.json(invalid, 400);
	const result = await c.env.DB.prepare("UPDATE sessions SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL AND access_token_hash = ? AND access_expires_at > ?")
		.bind(new Date().toISOString(), c.get("sessionId"), await hash(c.req.header("Authorization")!.slice(7)), new Date().toISOString()).run();
	if (!result.meta.changes) return c.json(unauthorized, 401);
	return c.body(null, 204);
});
