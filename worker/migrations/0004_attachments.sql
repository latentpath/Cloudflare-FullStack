-- No foreign key to todos: cleanup must survive deletion of the parent todo.
CREATE TABLE attachments (
  id TEXT PRIMARY KEY NOT NULL,
  todo_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  object_key TEXT NOT NULL UNIQUE,
  filename TEXT NOT NULL,
  content_type TEXT NOT NULL CHECK (content_type IN ('image/jpeg', 'image/png', 'application/pdf')),
  size INTEGER NOT NULL CHECK (size > 0 AND size <= 5242880),
  state TEXT NOT NULL CHECK (state IN ('pending', 'ready', 'deleting')),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  cleanup_after TEXT
);

CREATE INDEX idx_attachments_todo_state ON attachments (todo_id, state);
CREATE INDEX idx_attachments_cleanup ON attachments (state, expires_at, cleanup_after);
