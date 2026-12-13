CREATE TABLE users (
	id TEXT PRIMARY KEY
);

CREATE TABLE todos (
	id TEXT PRIMARY KEY,
	user_id TEXT NOT NULL REFERENCES users (id),
	title TEXT NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	completed INTEGER NOT NULL DEFAULT 0 CHECK (completed IN (0, 1)),
	created_at TEXT NOT NULL,
	updated_at TEXT NOT NULL
);

CREATE INDEX idx_todos_user_created_id
	ON todos (user_id, created_at DESC, id DESC);
