-- A pending invitation never grants access. Once a verified account is known,
-- a later owner of the same address cannot inherit this invitation.
CREATE TABLE organization_invitations (
    id TEXT PRIMARY KEY,
    organization_id TEXT NOT NULL,
    inviter_id TEXT NOT NULL,
    recipient_id TEXT REFERENCES users(id),
    email TEXT NOT NULL COLLATE NOCASE CHECK(length(email) BETWEEN 1 AND 512),
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL CHECK(expires_at>created_at),
    mail_status TEXT NOT NULL CHECK(mail_status IN ('sending','sent','failed','disabled')),
    UNIQUE(organization_id,email),
    FOREIGN KEY(inviter_id,organization_id) REFERENCES memberships(user_id,organization_id) ON DELETE CASCADE
) STRICT;
CREATE INDEX invitations_by_email ON organization_invitations(email);
CREATE INDEX invitations_by_recipient ON organization_invitations(recipient_id);
CREATE INDEX invitation_expiry ON organization_invitations(expires_at);
PRAGMA user_version=6;
