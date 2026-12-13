import { Hono } from "hono";
import { z } from "zod";
import { auth, authenticate, type AuthEnv } from "./auth";
import { attachments, cleanupAttachments } from "./attachments";

export type Bindings = Omit<Env, "DB" | "FILES"> & { DB: D1Database; FILES: R2Bucket; REGISTRATION_LIMITER: { limit(options: { key: string }): Promise<{ success: boolean }> } };

type TodoRow = {
	id: string;
	title: string;
	description: string;
	completed: number;
	created_at: string;
	updated_at: string;
};

type Todo = Omit<TodoRow, "completed"> & { completed: boolean };

const validationError = {
	error: { code: "VALIDATION_ERROR", message: "Invalid request" },
} as const;
const notFoundError = {
	error: { code: "NOT_FOUND", message: "Not found" },
} as const;

const codePointLength = (value: string) => Array.from(value).length;
const titleSchema = z
	.string()
	.trim()
	.min(1)
	.refine((value) => codePointLength(value) <= 200);
const descriptionSchema = z.string().refine(
	(value) => codePointLength(value) <= 2000,
);
const createTodoSchema = z
	.object({
		title: titleSchema,
		description: descriptionSchema.optional(),
	})
	.strict();
const updateTodoSchema = z
	.object({
		title: titleSchema,
		description: descriptionSchema,
		completed: z.boolean(),
	})
	.partial()
	.strict()
	.refine((value) => Object.keys(value).length > 0);
const todoIdSchema = z.uuid();

// Allows the maximum valid fields even when every non-BMP character is JSON-escaped.
const maxTodoBodyBytes = 32 * 1024;
async function readTodoJson(request: Request): Promise<{ tooLarge: true } | { tooLarge: false; value: unknown }> {
	const reader = request.body?.getReader();
	if (!reader) throw new Error("Missing body");
	const chunks: Uint8Array[] = [];
	let size = 0;
	while (true) {
		const { done, value } = await reader.read();
		if (done) break;
		size += value.byteLength;
		if (size > maxTodoBodyBytes) {
			void reader.cancel().catch(() => {});
			return { tooLarge: true };
		}
		chunks.push(value);
	}
	const bytes = new Uint8Array(size);
	let offset = 0;
	for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
	return { tooLarge: false, value: JSON.parse(new TextDecoder().decode(bytes)) };
}

function toTodo(row: TodoRow): Todo {
	return { ...row, completed: row.completed === 1 };
}

export function createApp(options: { includeTestRoute?: boolean } = {}) {
	const app = new Hono<AuthEnv>().basePath("/api/v1");

	app.get("/health", (c) =>
		c.json({ status: "ok", environment: c.env.ENVIRONMENT }),
	);

	app.route("/auth", auth);
	app.use("/todos", authenticate);
	app.use("/todos/*", authenticate);
	app.route("/todos/:todoId/attachments", attachments);

	app.get("/todos", async (c) => {
		const params = new URL(c.req.url).searchParams;
		const allowed = new Set(["q", "completed", "limit", "cursor"]);
		for (const key of params.keys()) {
			if (!allowed.has(key) || params.getAll(key).length !== 1) return c.json(validationError, 400);
		}
		const q = (params.get("q") ?? "").trim();
		const completed = params.get("completed");
		const rawLimit = params.get("limit") ?? "20";
		if (codePointLength(q) > 200 || (completed !== null && completed !== "true" && completed !== "false") || !/^\d+$/.test(rawLimit) || Number(rawLimit) < 1 || Number(rawLimit) > 100) return c.json(validationError, 400);
		const limit = Number(rawLimit);
		let cursor: { created_at: string; id: string } | undefined;
		if (params.has("cursor")) {
			try {
				const encoded = params.get("cursor")!;
				if (!/^[A-Za-z0-9_-]{1,2048}$/.test(encoded)) throw new Error();
				const decoded = JSON.parse(new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(Uint8Array.from(atob(encoded.replace(/-/g, '+').replace(/_/g, '/')), ch => ch.charCodeAt(0))));
				if (!decoded || Object.keys(decoded).sort().join(',') !== 'completed,created_at,id,q,v' || decoded.v !== 1 || decoded.q !== q || decoded.completed !== completed || typeof decoded.created_at !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(decoded.created_at) || Number.isNaN(Date.parse(decoded.created_at)) || new Date(decoded.created_at).toISOString() !== decoded.created_at || typeof decoded.id !== 'string' || !todoIdSchema.safeParse(decoded.id).success) throw new Error();
				cursor = decoded;
			} catch { return c.json(validationError, 400); }
		}
		const clauses = ["user_id = ?"];
		const values: (string | number)[] = [c.get("userId")];
		if (completed !== null) { clauses.push("completed = ?"); values.push(completed === "true" ? 1 : 0); }
		if (q) {
			const pattern = '%' + q.replace(/[\\%_]/g, (ch) => '\\' + ch) + '%';
			// D1 limits LIKE pattern bytes. SQLite lower(), like default LIKE,
			// folds ASCII only; instr keeps long searches literal.
			if (q.includes('\0') || new TextEncoder().encode(pattern).length > 100) {
				clauses.push("instr(lower(title), lower(?)) > 0"); values.push(q);
			} else { clauses.push("(title LIKE ? ESCAPE '\\' OR (instr(title, char(0)) > 0 AND instr(lower(title), lower(?)) > 0))"); values.push(pattern, q); }
		}
		if (cursor) { clauses.push("(created_at < ? OR (created_at = ? AND id < ?))"); values.push(cursor.created_at, cursor.created_at, cursor.id); }
		values.push(limit + 1);
		const { results } = await c.env.DB.prepare(`SELECT id, title, description, completed, created_at, updated_at FROM todos WHERE ${clauses.join(" AND ")} ORDER BY created_at DESC, id DESC LIMIT ?`).bind(...values).all<TodoRow>();
		const page = results.slice(0, limit);
		let next_cursor: string | null = null;
		if (results.length > limit) {
			const last = page[page.length - 1];
			const bytes = new TextEncoder().encode(JSON.stringify({ v: 1, created_at: last.created_at, id: last.id, q, completed }));
			next_cursor = btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
		}
		return c.json({ data: page.map(toTodo), next_cursor });
	});

	app.get("/todos/:id", async (c) => {
		const id = todoIdSchema.safeParse(c.req.param("id"));
		if (!id.success) return c.json(validationError, 400);

		const todo = await c.env.DB.prepare(
			"SELECT id, title, description, completed, created_at, updated_at FROM todos WHERE id = ? AND user_id = ?",
		)
			.bind(id.data, c.get("userId"))
			.first<TodoRow>();
		if (!todo) return c.json(notFoundError, 404);
		return c.json({ data: toTodo(todo) });
	});

	app.post("/todos", async (c) => {
		let input: unknown;
		try {
			const body = await readTodoJson(c.req.raw);
			if (body.tooLarge) return c.json({ error: { code: "PAYLOAD_TOO_LARGE", message: "Payload too large" } }, 413);
			input = body.value;
		} catch {
			return c.json(validationError, 400);
		}
		const parsed = createTodoSchema.safeParse(input);
		if (!parsed.success) return c.json(validationError, 400);

		const id = crypto.randomUUID();
		const timestamp = new Date().toISOString();
		const todo: Todo = {
			id,
			title: parsed.data.title,
			description: parsed.data.description ?? "",
			completed: false,
			created_at: timestamp,
			updated_at: timestamp,
		};
		await c.env.DB.prepare(
			"INSERT INTO todos (id, user_id, title, description, completed, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
		)
			.bind(
				todo.id,
				c.get("userId"),
				todo.title,
				todo.description,
				0,
				timestamp,
				timestamp,
			)
			.run();
		return c.json({ data: todo }, 201);
	});

	app.patch("/todos/:id", async (c) => {
		const id = todoIdSchema.safeParse(c.req.param("id"));
		if (!id.success) return c.json(validationError, 400);

		let input: unknown;
		try {
			const body = await readTodoJson(c.req.raw);
			if (body.tooLarge) return c.json({ error: { code: "PAYLOAD_TOO_LARGE", message: "Payload too large" } }, 413);
			input = body.value;
		} catch {
			return c.json(validationError, 400);
		}
		const parsed = updateTodoSchema.safeParse(input);
		if (!parsed.success) return c.json(validationError, 400);

		const assignments: string[] = [];
		const values: (string | number)[] = [];
		if (parsed.data.title !== undefined) {
			assignments.push("title = ?");
			values.push(parsed.data.title);
		}
		if (parsed.data.description !== undefined) {
			assignments.push("description = ?");
			values.push(parsed.data.description);
		}
		if (parsed.data.completed !== undefined) {
			assignments.push("completed = ?");
			values.push(parsed.data.completed ? 1 : 0);
		}
		const timestamp = new Date().toISOString();
		assignments.push("updated_at = ?");
		values.push(timestamp, id.data, c.get("userId"));

		const result = await c.env.DB.prepare(
			`UPDATE todos SET ${assignments.join(", ")} WHERE id = ? AND user_id = ?`,
		)
			.bind(...values)
			.run();
		if (result.meta.changes === 0) return c.json(notFoundError, 404);

		const todo = await c.env.DB.prepare(
			"SELECT id, title, description, completed, created_at, updated_at FROM todos WHERE id = ? AND user_id = ?",
		)
			.bind(id.data, c.get("userId"))
			.first<TodoRow>();
		if (!todo) return c.json(notFoundError, 404);
		return c.json({ data: toTodo(todo) });
	});

	app.delete("/todos/:id", async (c) => {
		const id = todoIdSchema.safeParse(c.req.param("id"));
		if (!id.success) return c.json(validationError, 400);

		const [, result] = await c.env.DB.batch([
			c.env.DB.prepare("UPDATE attachments SET state = 'deleting', cleanup_after = NULL, delete_after = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+1 day') WHERE todo_id = ? AND user_id = ? AND state IN ('pending', 'ready')").bind(id.data, c.get("userId")),
			c.env.DB.prepare("DELETE FROM todos WHERE id = ? AND user_id = ?").bind(id.data, c.get("userId")),
		]);
		if (result.meta.changes === 0) return c.json(notFoundError, 404);
		return c.body(null, 204);
	});

	if (options.includeTestRoute) {
		app.get("/test-error", () => {
			throw new Error("test-only internal error");
		});
	}

	app.notFound((c) =>
		c.json({ error: { code: "NOT_FOUND", message: "Not found" } }, 404),
	);

	app.onError((error, c) => {
		console.error("Unhandled request error");
		return c.json(
			{ error: { code: "INTERNAL_ERROR", message: "Internal server error" } },
			500,
		);
	});

	return app;
}

const app = createApp();
export default {
	fetch: app.fetch,
	scheduled(_controller: ScheduledController, env: Bindings, ctx: ExecutionContext) {
		ctx.waitUntil(cleanupAttachments(env.DB, env.FILES));
	},
};
