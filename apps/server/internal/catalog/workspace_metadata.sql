-- Keep the original registration name immutable for request ID replay.
CREATE TABLE workspace_metadata (
    workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id),
    display_name TEXT NOT NULL,
    deleted INTEGER NOT NULL CHECK(deleted IN (0,1)),
    revision INTEGER NOT NULL CHECK(revision > 0)
) STRICT;
PRAGMA user_version=2;
