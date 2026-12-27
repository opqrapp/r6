ALTER TABLE organization_invitations ADD COLUMN message TEXT NOT NULL DEFAULT ''
    CHECK(length(message) <= 240 AND instr(message, char(0)) = 0);
PRAGMA user_version=7;
