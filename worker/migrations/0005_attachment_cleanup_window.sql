ALTER TABLE attachments ADD COLUMN delete_after TEXT;
UPDATE attachments SET delete_after = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '+1 day') WHERE state = 'deleting' AND delete_after IS NULL;
