-- Addresses from older ID tokens were display-only. A fresh sign-in confirms
-- the address before it can be used to pick an account for an invitation.
ALTER TABLE users ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0
    CHECK(email_verified IN (0,1));
CREATE INDEX verified_emails ON users(email COLLATE NOCASE) WHERE email_verified=1;

-- An empty document is an explicit workspace grant. A single-document grant
-- has its own remote UUID and sync cursor, independent of all other copies.
CREATE TABLE grants (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id),
    document TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id),
    role TEXT NOT NULL CHECK(role IN ('editor','viewer')),
    UNIQUE(workspace_id, user_id, document)
) STRICT;
CREATE INDEX granted_to ON grants(user_id,workspace_id,document);
PRAGMA user_version=3;
