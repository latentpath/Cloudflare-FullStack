import { SELF } from "cloudflare:test";
import { env } from "cloudflare:workers";

export async function newSession(): Promise<{ user: string; access: string; refresh: string }> {
	const response = await SELF.fetch("https://example.com/api/v1/auth/anonymous", {
		method: "POST", headers: { "content-type": "application/json", "CF-Connecting-IP": crypto.randomUUID() }, body: "{}",
	});
	if (response.status !== 201) throw new Error(`registration failed: ${response.status}`);
	const { data } = await response.json() as { data: { access_token: string; refresh_token: string } };
	const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(data.access_token));
	const hash = Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
	const session = await env.DB.prepare("SELECT user_id FROM sessions WHERE access_token_hash = ?").bind(hash).first<{ user_id: string }>();
	if (!session) throw new Error("session missing");
	return { user: session.user_id, access: data.access_token, refresh: data.refresh_token };
}
