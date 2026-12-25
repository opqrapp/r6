CREATE TABLE users (
    id TEXT PRIMARY KEY,
    google_sub TEXT NOT NULL UNIQUE,
    email TEXT NOT NULL
) STRICT;
CREATE TABLE organizations (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    personal_for_user_id TEXT UNIQUE REFERENCES users(id)
) STRICT;
CREATE TABLE memberships (
    user_id TEXT NOT NULL REFERENCES users(id),
    organization_id TEXT NOT NULL REFERENCES organizations(id),
    role TEXT NOT NULL CHECK(role = 'admin'),
    PRIMARY KEY(user_id, organization_id)
) STRICT;
CREATE TABLE sessions (
    token_digest BLOB PRIMARY KEY CHECK(length(token_digest)=32),
    user_id TEXT NOT NULL REFERENCES users(id),
    expires_at INTEGER NOT NULL,
    revoked_at INTEGER
) STRICT;
CREATE INDEX session_expiry ON sessions(expires_at);
CREATE TABLE workspaces (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL REFERENCES organizations(id),
    name TEXT NOT NULL,
    registered_by TEXT NOT NULL REFERENCES users(id),
    request_id TEXT NOT NULL,
    UNIQUE(registered_by, request_id)
) STRICT;
CREATE INDEX organization_spaces ON workspaces(organization_id, id);
CREATE TABLE legacy_bindings (
    server TEXT NOT NULL,
    legacy_id TEXT NOT NULL,
    workspace_id TEXT NOT NULL UNIQUE REFERENCES workspaces(id),
    user_id TEXT NOT NULL REFERENCES users(id),
    PRIMARY KEY(server, legacy_id),
    CHECK(legacy_id = workspace_id)
) STRICT;
PRAGMA user_version=1;
