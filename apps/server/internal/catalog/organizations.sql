-- Keep existing owners and their organization IDs when allowing ordinary members.
CREATE TABLE organization_members (
    user_id TEXT NOT NULL REFERENCES users(id),
    organization_id TEXT NOT NULL REFERENCES organizations(id),
    role TEXT NOT NULL CHECK(role IN ('admin','member')),
    PRIMARY KEY(user_id, organization_id)
) STRICT;
INSERT INTO organization_members SELECT user_id, organization_id, role FROM memberships;
DROP TABLE memberships;
ALTER TABLE organization_members RENAME TO memberships;
CREATE INDEX members_by_organization ON memberships(organization_id, user_id);
PRAGMA user_version=4;
