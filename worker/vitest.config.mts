import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import { readD1Migrations, cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

const projectDir = dirname(fileURLToPath(import.meta.url));

export default defineConfig({
	plugins: [
		cloudflareTest(async () => ({
			wrangler: { configPath: "./wrangler.jsonc" },
			miniflare: {
				bindings: {
					TEST_MIGRATIONS: await readD1Migrations(
						resolve(projectDir, "migrations"),
					),
				},
			},
		})),
	],
	test: {
		setupFiles: ["./test/apply-migrations.ts"],
	},
});
