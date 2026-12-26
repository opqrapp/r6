CREATE TABLE organization_agents (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    revision TEXT NOT NULL,
    name TEXT NOT NULL COLLATE NOCASE,
    base_url TEXT NOT NULL,
    model TEXT NOT NULL,
    prompt TEXT NOT NULL,
    sealed_token BLOB NOT NULL CHECK(length(sealed_token)>28),
    UNIQUE(organization_id,name)
) STRICT;
PRAGMA user_version=5;
