CREATE TABLE IF NOT EXISTS managed_moves (
 workspace TEXT PRIMARY KEY REFERENCES workspaces(id)
) STRICT;
CREATE TABLE IF NOT EXISTS management_requests (
 workspace TEXT PRIMARY KEY REFERENCES workspaces(id),
 id TEXT NOT NULL UNIQUE,
 sender TEXT NOT NULL REFERENCES users(id),
 source TEXT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
 destination TEXT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
 access_revision TEXT NOT NULL,
 revision INTEGER NOT NULL,
 CHECK(source<>destination)
) STRICT;
CREATE INDEX IF NOT EXISTS management_receiver ON management_requests(destination);
CREATE TRIGGER IF NOT EXISTS management_member_removed AFTER DELETE ON memberships BEGIN
 DELETE FROM management_requests WHERE sender=OLD.user_id AND
 (source=OLD.organization_id OR destination=OLD.organization_id);
END;
CREATE TRIGGER IF NOT EXISTS management_metadata_change AFTER INSERT ON workspace_metadata BEGIN
 DELETE FROM management_requests WHERE workspace=NEW.workspace_id;
END;
CREATE TRIGGER IF NOT EXISTS management_metadata_update AFTER UPDATE ON workspace_metadata BEGIN
 DELETE FROM management_requests WHERE workspace=NEW.workspace_id;
END;
CREATE TRIGGER IF NOT EXISTS management_admin_changed AFTER UPDATE OF role ON memberships
WHEN OLD.role<>NEW.role BEGIN
 DELETE FROM management_requests WHERE source=OLD.organization_id OR destination=OLD.organization_id;
END;
CREATE TRIGGER IF NOT EXISTS management_admin_removed AFTER DELETE ON memberships WHEN OLD.role='admin' BEGIN
 DELETE FROM management_requests WHERE source=OLD.organization_id OR destination=OLD.organization_id;
END;
CREATE TRIGGER IF NOT EXISTS management_admin_added AFTER INSERT ON memberships WHEN NEW.role='admin' BEGIN
 DELETE FROM management_requests WHERE source=NEW.organization_id OR destination=NEW.organization_id;
END;
