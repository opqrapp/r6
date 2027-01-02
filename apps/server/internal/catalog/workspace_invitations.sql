CREATE TABLE workspace_invitations (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id),
    organization_id TEXT NOT NULL,
    inviter_id TEXT NOT NULL,
    recipient_id TEXT REFERENCES users(id),
    email TEXT NOT NULL COLLATE NOCASE CHECK(length(email) BETWEEN 1 AND 512),
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL CHECK(expires_at>created_at),
    mail_status TEXT NOT NULL CHECK(mail_status IN ('sending','sent','failed','disabled')),
    message TEXT NOT NULL CHECK(length(message)<=240),
    role TEXT NOT NULL CHECK(role IN ('editor','viewer')),
    UNIQUE(workspace_id,email),
    FOREIGN KEY(inviter_id,organization_id) REFERENCES memberships(user_id,organization_id) ON DELETE CASCADE
) STRICT;
CREATE INDEX workspace_invitation_address ON workspace_invitations(email);
CREATE INDEX workspace_invitation_recipient ON workspace_invitations(recipient_id);
CREATE INDEX workspace_invitation_expiry ON workspace_invitations(expires_at);

-- Reversing an administrative decision must never revive a stale invitation.
CREATE TRIGGER invitation_manager_demoted AFTER UPDATE OF role ON memberships WHEN NEW.role<>'admin' BEGIN
    DELETE FROM workspace_invitations WHERE organization_id=NEW.organization_id AND inviter_id=NEW.user_id;
END;
CREATE TRIGGER invitation_transferred AFTER UPDATE OF organization_id ON workspaces
WHEN NEW.organization_id<>OLD.organization_id BEGIN
    DELETE FROM workspace_invitations WHERE workspace_id=NEW.id;
END;
CREATE TRIGGER invitation_archived AFTER INSERT ON workspace_metadata WHEN NEW.deleted BEGIN
    DELETE FROM workspace_invitations WHERE workspace_id=NEW.workspace_id;
END;
CREATE TRIGGER invitation_rearchived AFTER UPDATE OF deleted ON workspace_metadata WHEN NEW.deleted BEGIN
    DELETE FROM workspace_invitations WHERE workspace_id=NEW.workspace_id;
END;
CREATE TRIGGER invitation_blocked AFTER INSERT ON organization_blocks BEGIN
    DELETE FROM workspace_invitations WHERE organization_id=NEW.organization_id
        AND (recipient_id=NEW.user_id OR inviter_id=NEW.user_id);
END;
CREATE TRIGGER invitation_direct_access AFTER INSERT ON grants WHEN NEW.document='' BEGIN
    DELETE FROM workspace_invitations WHERE workspace_id=NEW.workspace_id AND recipient_id=NEW.user_id;
END;
CREATE TRIGGER invitation_team_access AFTER INSERT ON organization_grants BEGIN
    DELETE FROM workspace_invitations WHERE workspace_id=NEW.workspace_id
        AND recipient_id IN (SELECT user_id FROM memberships WHERE organization_id=NEW.organization_id);
END;
-- Joining a team may leave an explicitly shared workspace inaccessible.
CREATE TRIGGER invitation_member_added AFTER INSERT ON memberships BEGIN
    DELETE FROM workspace_invitations WHERE recipient_id=NEW.user_id
        AND workspace_id IN (SELECT workspace_id FROM workspace_paths WHERE user_id=NEW.user_id);
END;
CREATE TRIGGER invitation_member_promoted AFTER UPDATE OF role ON memberships WHEN NEW.role='admin' BEGIN
    DELETE FROM workspace_invitations WHERE recipient_id=NEW.user_id AND organization_id=NEW.organization_id;
END;
CREATE TRIGGER invitation_member_removed AFTER DELETE ON memberships BEGIN
    DELETE FROM workspace_invitations WHERE recipient_id=OLD.user_id AND organization_id=OLD.organization_id;
END;
CREATE TABLE server_admin_identities (
    email TEXT PRIMARY KEY COLLATE NOCASE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE
) STRICT;
PRAGMA user_version=10;
