import { SELF } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { newSession } from "./session-helper";
import { env } from "cloudflare:workers";
import { createApp } from "../src/index";

describe("anonymous sessions", () => {
	it("requires authentication for todos", async () => {
		const response = await SELF.fetch("https://example.com/api/v1/todos");
		expect(response.status).toBe(401);
	});

	it("rate limits registrations per trusted client identifier", async () => {
		const url = "https://example.com/api/v1/auth/anonymous";
		const register = (ip: string) => SELF.fetch(url, {
			method: "POST",
			headers: { "content-type": "application/json", "CF-Connecting-IP": ip },
			body: "{}",
		});
		const ip = `198.51.100.${Math.floor(Math.random() * 200) + 1}`;
		let last: Response | undefined;
		for (let i = 0; i < 11; i++) last = await register(ip);
		expect(last?.status).toBe(429);
		expect(last?.headers.get("Retry-After")).toBe("60");
		expect((await register(`203.0.113.${Math.floor(Math.random() * 200) + 1}`)).status).toBe(201);
	});

	it("fails closed when the trusted client identifier is missing", async () => {
		const response = await SELF.fetch("https://example.com/api/v1/auth/anonymous", {
			method: "POST", headers: { "content-type": "application/json" }, body: "{}",
		});
		expect(response.status).toBe(503);
	});

	it("returns a server error when the registration limiter fails", async () => {
		const app = createApp();
		const response = await app.request("https://example.com/api/v1/auth/anonymous", {
			method: "POST", headers: { "content-type": "application/json", "CF-Connecting-IP": "198.51.100.250" }, body: "{}",
		}, {
			DB: env.DB,
			ENVIRONMENT: "local",
			REGISTRATION_LIMITER: { limit: async () => { throw new Error("limiter unavailable"); } },
		});
		expect(response.status).toBe(500);
		expect(await response.json()).toEqual({ error: { code: "INTERNAL_ERROR", message: "Internal server error" } });
	});

	it("rotates refresh credentials once and revokes the session", async () => {
		const register = await SELF.fetch("https://example.com/api/v1/auth/anonymous", {
			method: "POST", headers: { "content-type": "application/json", "CF-Connecting-IP": "192.0.2.1" }, body: "{}",
		});
		expect(register.status).toBe(201);
		const { data } = await register.json() as { data: { access_token: string; refresh_token: string } };
		const refresh = () => SELF.fetch("https://example.com/api/v1/auth/refresh", {
			method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ refresh_token: data.refresh_token }),
		});
		const results = await Promise.all([refresh(), refresh()]);
		expect(results.map((r) => r.status).sort()).toEqual([200, 401]);
		const next = await results.find((r) => r.status === 200)!.json() as { data: { access_token: string; refresh_token: string } };
		expect((await SELF.fetch("https://example.com/api/v1/todos", { headers: { authorization: `Bearer ${data.access_token}` } })).status).toBe(401);
		const revoked = await SELF.fetch("https://example.com/api/v1/auth/revoke", {
			method: "POST", headers: { "content-type": "application/json", authorization: `Bearer ${next.data.access_token}` }, body: "{}",
		});
		expect(revoked.status).toBe(204);
		const after = await SELF.fetch("https://example.com/api/v1/todos", { headers: { authorization: `Bearer ${next.data.access_token}` } });
		expect(after.status).toBe(401);
		const refreshAfterRevoke = await SELF.fetch("https://example.com/api/v1/auth/refresh", {
			method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ refresh_token: next.data.refresh_token }),
		});
		expect(refreshAfterRevoke.status).toBe(401);
	});

	it("never revives a session when refresh races successful revocation", async () => {
		const session = await newSession();
		const [refresh, revoke] = await Promise.all([
			SELF.fetch("https://example.com/api/v1/auth/refresh", {
				method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ refresh_token: session.refresh }),
			}),
			SELF.fetch("https://example.com/api/v1/auth/revoke", {
				method: "POST", headers: { "content-type": "application/json", authorization: `Bearer ${session.access}` }, body: "{}",
			}),
		]);
		expect([200, 401]).toContain(refresh.status);
		expect([204, 401]).toContain(revoke.status);
		if (revoke.status === 204) {
			expect(refresh.status).toBe(401);
			expect((await SELF.fetch("https://example.com/api/v1/todos", { headers: { authorization: `Bearer ${session.access}` } })).status).toBe(401);
		} else {
			expect(refresh.status).toBe(200);
		}
	});

	it("isolates users and rejects forged ownership", async () => {
		const a = await newSession();
		const b = await newSession();
		const call = (access: string, path: string, init: RequestInit = {}) => {
			const headers = new Headers(init.headers);
			headers.set("authorization", `Bearer ${access}`);
			headers.set("content-type", "application/json");
			return SELF.fetch(`https://example.com/api/v1/todos${path}`, { ...init, headers });
		};
		const created = await call(b.access, "", { method: "POST", body: JSON.stringify({ title: "B private" }) });
		const { data } = await created.json() as { data: { id: string } };
		expect((await call(a.access, `/${data.id}`)).status).toBe(404);
		expect((await call(a.access, `/${data.id}`, { method: "PATCH", body: '{"completed":true}' })).status).toBe(404);
		expect((await call(a.access, `/${data.id}`, { method: "DELETE" })).status).toBe(404);
		expect(await (await call(a.access, "?q=private&completed=false&limit=1")).json()).toEqual({ data: [], next_cursor: null });
		expect((await call(a.access, "", { method: "POST", body: JSON.stringify({ title: "forged", user_id: b.user }) })).status).toBe(400);
	});

	it("stores only hashes and rejects invalid request bodies", async () => {
		const url = "https://example.com/api/v1/auth/anonymous";
		const headers = { "content-type": "application/json", "CF-Connecting-IP": crypto.randomUUID() };
		expect((await SELF.fetch(url, { method: "POST", headers, body: '{"extra":1}' })).status).toBe(400);
		expect((await SELF.fetch(url, { method: "POST", headers, body: `{"x":"${"a".repeat(1100)}"}` })).status).toBe(400);
		const response = await SELF.fetch(url, { method: "POST", headers, body: "{}" });
		expect(response.headers.get("Cache-Control")).toBe("no-store");
		const { data } = await response.json() as { data: { access_token: string; refresh_token: string } };
		expect(data.access_token).not.toBe(data.refresh_token);
		const digest = async (value: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))), b => b.toString(16).padStart(2, "0")).join("");
		const row = await env.DB.prepare("SELECT access_token_hash, refresh_token_hash FROM sessions WHERE access_token_hash = ?").bind(await digest(data.access_token)).first<{access_token_hash: string; refresh_token_hash: string}>();
		expect(row).toEqual({ access_token_hash: await digest(data.access_token), refresh_token_hash: await digest(data.refresh_token) });
	});

	it("does not leave a user behind when session insertion fails", async () => {
		const before = await env.DB.prepare("SELECT count(*) AS count FROM users").first<{ count: number }>();
		await env.DB.exec("CREATE TRIGGER reject_session_insert BEFORE INSERT ON sessions BEGIN SELECT RAISE(ABORT, 'injected failure'); END");
		try {
			const response = await SELF.fetch("https://example.com/api/v1/auth/anonymous", {
				method: "POST",
				headers: { "content-type": "application/json", "CF-Connecting-IP": "198.51.100.249" },
				body: "{}",
			});
			expect(response.status).toBe(500);
			const after = await env.DB.prepare("SELECT count(*) AS count FROM users").first<{ count: number }>();
			expect(after?.count).toBe(before?.count);
		} finally {
			await env.DB.exec("DROP TRIGGER reject_session_insert");
		}
	});

	it("rejects expired access", async () => {
		const session = await newSession();
		await env.DB.prepare("UPDATE sessions SET access_expires_at = ? WHERE user_id = ?").bind("2000-01-01T00:00:00.000Z", session.user).run();
		const response = await SELF.fetch("https://example.com/api/v1/todos", { headers: { authorization: `Bearer ${session.access}` } });
		expect(response.status).toBe(401);
	});
});
