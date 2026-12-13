import {
	createExecutionContext,
	waitOnExecutionContext,
	SELF,
} from "cloudflare:test";
import { env } from "cloudflare:workers"
import { describe, it, expect } from "vitest";
import worker, { createApp } from "../src/index";

// For now, you'll need to do something like this to get a correctly-typed
// `Request` to pass to `worker.fetch()`.
const IncomingRequest = Request<unknown, IncomingRequestCfProperties>;

describe("health check worker", () => {
	it("returns local health status as JSON", async () => {
		const request = new IncomingRequest("http://example.com/api/v1/health");
		// Create an empty context to pass to `worker.fetch()`.
		const ctx = createExecutionContext();
		const response = await worker.fetch(request, env, ctx);
		// Wait for all `Promise`s passed to `ctx.waitUntil()` to settle before running test assertions
		await waitOnExecutionContext(ctx);
		expect(response.status).toBe(200);
		expect(response.headers.get("content-type")).toContain("application/json");
		expect(await response.json()).toEqual({ status: "ok", environment: "local" });
	});

	it("returns a JSON 404 for unknown paths", async () => {
		const response = await SELF.fetch("https://example.com/unknown");
		expect(response.status).toBe(404);
		expect(response.headers.get("content-type")).toContain("application/json");
		expect(await response.json()).toEqual({
			error: { code: "NOT_FOUND", message: "Not found" },
		});
	});

	it("returns a consistent JSON response for unhandled errors", async () => {
		const testApp = createApp({ includeTestRoute: true });
		const request = new IncomingRequest("http://example.com/api/v1/test-error");
		const ctx = createExecutionContext();
		const response = await testApp.fetch(request, env, ctx);
		await waitOnExecutionContext(ctx);
		expect(response.status).toBe(500);
		expect(response.headers.get("content-type")).toContain("application/json");
		expect(await response.json()).toEqual({
			error: { code: "INTERNAL_ERROR", message: "Internal server error" },
		});
	});
});
