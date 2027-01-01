package catalog

// Start independent view-history clocks both when a team is linked and
// when a new member joins later. Re-joining cannot restore a revoked visit.
const teamViews = `
CREATE TRIGGER IF NOT EXISTS link_team_views AFTER INSERT ON organization_grants BEGIN
    INSERT INTO view_starts
    SELECT 'team:'||NEW.workspace_id||':'||NEW.organization_id,user_id,
        (SELECT coalesce(max(seq),0) FROM document_views)
    FROM memberships WHERE organization_id=NEW.organization_id;
END;
CREATE TRIGGER IF NOT EXISTS join_team_views AFTER INSERT ON memberships BEGIN
    INSERT INTO view_starts
    SELECT 'team:'||workspace_id||':'||NEW.organization_id,NEW.user_id,
        (SELECT coalesce(max(seq),0) FROM document_views)
    FROM organization_grants WHERE organization_id=NEW.organization_id;
END;
CREATE TRIGGER IF NOT EXISTS unlink_team_views AFTER DELETE ON organization_grants BEGIN
    DELETE FROM view_starts WHERE scope='team:'||OLD.workspace_id||':'||OLD.organization_id;
    DELETE FROM document_views WHERE workspace_id=OLD.workspace_id
        AND user_id IN (SELECT user_id FROM memberships WHERE organization_id=OLD.organization_id)
        AND user_id NOT IN (SELECT user_id FROM workspace_paths WHERE workspace_id=OLD.workspace_id);
END;
CREATE TRIGGER IF NOT EXISTS leave_team_views AFTER DELETE ON memberships BEGIN
    DELETE FROM view_starts WHERE user_id=OLD.user_id AND scope IN (
        SELECT 'team:'||workspace_id||':'||OLD.organization_id
        FROM organization_grants WHERE organization_id=OLD.organization_id);
    DELETE FROM document_views WHERE user_id=OLD.user_id AND workspace_id IN (
        SELECT workspace_id FROM organization_grants WHERE organization_id=OLD.organization_id)
        AND workspace_id NOT IN (SELECT workspace_id FROM workspace_paths WHERE user_id=OLD.user_id);
END;
CREATE TRIGGER IF NOT EXISTS resume_team_views AFTER DELETE ON organization_blocks BEGIN
    UPDATE view_starts SET after_seq=(SELECT coalesce(max(seq),0) FROM document_views)
    WHERE user_id=OLD.user_id AND scope IN (
        SELECT p.scope FROM unblocked_paths p JOIN workspaces w ON w.id=p.workspace_id
        WHERE p.user_id=OLD.user_id AND w.organization_id=OLD.organization_id);
END;
CREATE TRIGGER IF NOT EXISTS reset_management_views AFTER UPDATE OF organization_id ON workspaces
WHEN NEW.organization_id<>OLD.organization_id BEGIN
    DELETE FROM document_views WHERE workspace_id=NEW.id;
END;`
