import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { reserveAttachment } from "../src/attachments";

describe("attachment reservations", () => {
	it("atomically admits at most one concurrent reservation for the final slot", async () => {
		const user = crypto.randomUUID();
		const todo = crypto.randomUUID();
		const now = new Date().toISOString();
		await env.DB.prepare("INSERT INTO users (id) VALUES (?)").bind(user).run();
		await env.DB.prepare("INSERT INTO todos (id, user_id, title, created_at, updated_at) VALUES (?, ?, 'task', ?, ?)").bind(todo, user, now, now).run();
		const reserve = () => reserveAttachment(env.DB, {
			id: crypto.randomUUID(), todoId: todo, userId: user, objectKey: crypto.randomUUID(),
			filename: "a.pdf", contentType: "application/pdf", size: 4, createdAt: now, expiresAt: now,
		});
		expect(await reserve()).toBe(true);
		expect(await reserve()).toBe(true);
		const results = await Promise.all([reserve(), reserve()]);
		expect(results.filter(Boolean)).toHaveLength(1);
	});
});
