ALTER TABLE organization_invitations ADD COLUMN role TEXT NOT NULL DEFAULT 'member'
    CHECK(role IN ('member','admin'));
PRAGMA user_version=9;
