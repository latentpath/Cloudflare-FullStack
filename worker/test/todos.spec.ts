import { newSession } from "./session-helper";
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { SELF } from "cloudflare:test";

let FIXED_USER_ID: string;
let access: string;
const SECOND_USER_ID = "00000000-0000-4000-8000-000000000002";

async function request(path: string, init?: RequestInit): Promise<Response> {
	const headers = new Headers(init?.headers);
	headers.set("authorization", `Bearer ${access}`);
	return SELF.fetch(`https://example.com/api/v1/todos${path}`, { ...init, headers });
}

function json(body: unknown, method = "POST"): RequestInit {
	return {
		method,
		headers: { "content-type": "application/json" },
		body: JSON.stringify(body),
	};
}

async function insertTodo(
	id: string,
	userId: string,
	title = "Other user's task",
	createdAt = "2026-12-01T00:00:00.000Z",
): Promise<void> {
	await env.DB.prepare(
		"INSERT INTO todos (id, user_id, title, description, completed, created_at, updated_at) VALUES (?, ?, ?, '', 0, ?, ?)",
	)
		.bind(id, userId, title, createdAt, createdAt)
		.run();
}

describe("todo API", () => {
	beforeEach(async () => {
		await env.DB.prepare("DELETE FROM todos").run();
		await env.DB.prepare("DELETE FROM sessions").run();
		await env.DB.prepare("DELETE FROM users").run();
		const session = await newSession();
		FIXED_USER_ID = session.user; access = session.access;
	});

	it("lists an empty collection", async () => {
		const response = await request("");

		expect(response.status).toBe(200);
		expect(await response.json()).toEqual({ data: [], next_cursor: null });
	});

	it("creates a todo with server defaults and returns its fields", async () => {
		const response = await request("", json({ title: "  Buy milk  " }));
		const body = (await response.json()) as { data: Record<string, unknown> };

		expect(response.status).toBe(201);
		expect(body.data).toMatchObject({
			title: "Buy milk",
			description: "",
			completed: false,
		});
		expect(body.data.id).toMatch(
			/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
		);
		expect(body.data).not.toHaveProperty("user_id");
		expect(body.data.created_at).toEqual(body.data.updated_at);
		expect(body.data.created_at).toEqual(expect.stringMatching(/^\d{4}-\d\d-\d\dT.*Z$/));
	});

	it("lists todos newest first and returns an individual todo", async () => {
		const olderId = "00000000-0000-4000-8000-000000000010";
		const tiedFirstId = "00000000-0000-4000-8000-000000000011";
		const tiedSecondId = "00000000-0000-4000-8000-000000000012";
		const newerId = "00000000-0000-4000-8000-000000000013";
		await insertTodo(olderId, FIXED_USER_ID, "Older", "2026-12-01T00:00:00.000Z");
		await insertTodo(tiedFirstId, FIXED_USER_ID, "Tie first", "2026-12-02T00:00:00.000Z");
		await insertTodo(tiedSecondId, FIXED_USER_ID, "Tie second", "2026-12-02T00:00:00.000Z");
		await insertTodo(newerId, FIXED_USER_ID, "Newer", "2026-12-03T00:00:00.000Z");

		const list = await request("");
		expect(await list.json()).toMatchObject({
			data: [
				{ id: newerId },
				{ id: tiedSecondId },
				{ id: tiedFirstId },
				{ id: olderId },
			],
		});

		const detail = await request(`/${olderId}`);
		expect(detail.status).toBe(200);
		expect(await detail.json()).toMatchObject({
			data: { id: olderId, title: "Older", completed: false },
		});
	});

	it("patches only the supplied fields and stores booleans as integers", async () => {
		const created = await request(
			"",
			json({ title: "Draft", description: "Note" }),
		);
		const { data } = (await created.json()) as { data: { id: string } };
		await env.DB.prepare("UPDATE todos SET updated_at = ? WHERE id = ?")
			.bind("2026-12-01T00:00:00.000Z", data.id)
			.run();

		const response = await request(
			`/${data.id}`,
			json({ completed: true }, "PATCH"),
		);

		expect(response.status).toBe(200);
		expect(await response.json()).toMatchObject({
			data: { id: data.id, title: "Draft", description: "Note", completed: true },
		});
		const stored = await env.DB.prepare(
			"SELECT completed, updated_at FROM todos WHERE id = ?",
		)
			.bind(data.id)
			.first<{ completed: number; updated_at: string }>();
		expect(stored?.completed).toBe(1);
		expect(stored?.updated_at).not.toBe("2026-12-01T00:00:00.000Z");
	});

	it("deletes an owned todo and then returns not found", async () => {
		const created = await request("", json({ title: "Temporary" }));
		const { data } = (await created.json()) as { data: { id: string } };

		const deleted = await request(`/${data.id}`, { method: "DELETE" });
		expect(deleted.status).toBe(204);
		expect(await deleted.text()).toBe("");

		const detail = await request(`/${data.id}`);
		expect(detail.status).toBe(404);
		expect(await detail.json()).toEqual({
			error: { code: "NOT_FOUND", message: "Not found" },
		});
	});

	it.each([
		["blank title", { title: " \t\n " }],
		["title longer than 200 code points", { title: "x".repeat(201) }],
		["description longer than 2000 code points", {
			title: "Valid",
			description: "x".repeat(2001),
		}],
		["non-string title", { title: 1 }],
		["null description", { title: "Valid", description: null }],
		["unknown field", { title: "Valid", extra: true }],
		["client-supplied user id", { title: "Valid", user_id: SECOND_USER_ID }],
	])("rejects %s", async (_name, body) => {
		const response = await request("", json(body));

		expect(response.status).toBe(400);
		expect(await response.json()).toEqual({
			error: { code: "VALIDATION_ERROR", message: "Invalid request" },
		});
	});

	it("accepts title and description at their Unicode code point limits", async () => {
		const title = "🧭".repeat(200);
		const description = "🧭".repeat(2000);
		const response = await request("", json({ title, description }));

		expect(response.status).toBe(201);
		expect(await response.json()).toMatchObject({ data: { title, description } });
	});

	it.each([["POST", ""], ["PATCH", "/00000000-0000-4000-8000-000000000010"]] as const)(
		"rejects an oversized streamed %s body without trusting its length", async (method, path) => {
			const encoder = new TextEncoder();
			const chunks = ['{"title":"', "x".repeat(20_000), "x".repeat(20_000), '"}'];
			const body = new ReadableStream<Uint8Array>({
				pull(controller) {
					const chunk = chunks.shift();
					if (chunk === undefined) controller.close();
					else controller.enqueue(encoder.encode(chunk));
				},
			});
			const response = await request(path, { method, headers: { "content-type": "application/json", "content-length": "1" }, body });
			expect(response.status).toBe(413);
		});

	it("accepts maximally escaped valid fields", async () => {
		const response = await request("", { method: "POST", headers: { "content-type": "application/json" }, body: `{"title":"${"\\ud83e\\udded".repeat(200)}","description":"${"\\ud83e\\udded".repeat(2000)}"}` });
		expect(response.status).toBe(201);
	});

	it.each([["POST", ""], ["PATCH", "/00000000-0000-4000-8000-000000000010"]] as const)(
		"rejects oversized %s JSON whitespace without a length header", async (method, path) => {
			const body = new ReadableStream<Uint8Array>({
				start(controller) {
					controller.enqueue(new TextEncoder().encode(" ".repeat(32 * 1024 + 1)));
					controller.close();
				},
			});
			const response = await request(path, { method, body });
			expect(response.status).toBe(413);
		});

	it("accepts a valid JSON body exactly at the byte limit", async () => {
		const body = '{"title":"Valid"}';
		const response = await request("", { method: "POST", body: body + " ".repeat(32 * 1024 - body.length) });
		expect(response.status).toBe(201);
	});

	it("rejects malformed JSON", async () => {
		const response = await request("", {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: "{",
		});

		expect(response.status).toBe(400);
		expect(await response.json()).toEqual({
			error: { code: "VALIDATION_ERROR", message: "Invalid request" },
		});
	});

	it.each([
		["empty patch", {}],
		["invalid title type", { title: 1 }],
		["invalid description type", { description: null }],
		["invalid completion type", { completed: 1 }],
		["unknown patch field", { due_date: "tomorrow" }],
		["client-supplied user id", { user_id: SECOND_USER_ID }],
	])("rejects %s", async (_name, body) => {
		const created = await request("", json({ title: "Existing" }));
		const { data } = (await created.json()) as { data: { id: string } };
		const response = await request(`/${data.id}`, json(body, "PATCH"));

		expect(response.status).toBe(400);
		expect(await response.json()).toEqual({
			error: { code: "VALIDATION_ERROR", message: "Invalid request" },
		});
	});

	it("rejects malformed and absent resource ids with the contracted statuses", async () => {
		for (const method of ["GET", "PATCH", "DELETE"] as const) {
			const invalid = await request("/not-a-uuid", {
				method,
				...(method === "PATCH" ? json({ title: "Valid" }, method) : {}),
			});
			expect(invalid.status).toBe(400);

			const absent = await request(
				"/00000000-0000-4000-8000-000000000099",
				{
					method,
					...(method === "PATCH" ? json({ title: "Valid" }, method) : {}),
				},
			);
			expect(absent.status).toBe(404);
		}
	});

	it("does not expose or modify another user's todo", async () => {
		const otherTodoId = "00000000-0000-4000-8000-000000000003";
		await env.DB.prepare("INSERT INTO users (id) VALUES (?)")
			.bind(SECOND_USER_ID)
			.run();
		await insertTodo(otherTodoId, SECOND_USER_ID);

		const invalidList = await request(`?user_id=${SECOND_USER_ID}`, {
			headers: { "x-user-id": SECOND_USER_ID },
		});
		expect(invalidList.status).toBe(400);
		const list = await request("", { headers: { "x-user-id": SECOND_USER_ID } });
		expect(await list.json()).toEqual({ data: [], next_cursor: null });
		for (const method of ["GET", "PATCH", "DELETE"] as const) {
			const response = await request(`/${otherTodoId}`, {
				method,
				...(method === "PATCH" ? json({ title: "Stolen" }, method) : {}),
			});
			expect(response.status).toBe(404);
		}

		const stored = await env.DB.prepare(
			"SELECT title FROM todos WHERE id = ? AND user_id = ?",
		)
			.bind(otherTodoId, SECOND_USER_ID)
			.first<{ title: string }>();
		expect(stored?.title).toBe("Other user's task");
	});
});
