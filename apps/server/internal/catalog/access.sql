-- Absence of a receipt means an older client registered the space. Only
-- those spaces inherit editor access for all members of the managing team.
CREATE TABLE workspace_access (
    workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id),
    registration TEXT NOT NULL
) STRICT;
-- A shared creation may be backed up before the first event exists.
CREATE TABLE pending_access (
    workspace_id TEXT PRIMARY KEY REFERENCES workspace_access(workspace_id)
) STRICT;
CREATE TABLE organization_grants (
    workspace_id TEXT NOT NULL REFERENCES workspaces(id),
    organization_id TEXT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('editor','viewer')),
    PRIMARY KEY(workspace_id,organization_id)
) STRICT;
CREATE INDEX received_spaces ON organization_grants(organization_id,workspace_id);

-- "Internal" is deliberately narrower than edit access. External teams
-- cannot archive, move between workspaces or run the managing team's agents.
CREATE VIEW unblocked_paths(workspace_id,user_id,role,internal,scope) AS
    SELECT w.id,m.user_id,CASE m.role WHEN 'admin' THEN 'owner' ELSE 'editor' END,
        m.role='member','org:'||m.organization_id
    FROM memberships m JOIN workspaces w ON w.organization_id=m.organization_id
    WHERE m.role='admin' OR NOT EXISTS(SELECT 1 FROM workspace_access a WHERE a.workspace_id=w.id)
    UNION ALL
    SELECT g.workspace_id,m.user_id,g.role,g.organization_id=w.organization_id AND g.role='editor',
        'team:'||g.workspace_id||':'||g.organization_id
    FROM organization_grants g JOIN memberships m ON m.organization_id=g.organization_id
    JOIN workspaces w ON w.id=g.workspace_id
    UNION ALL
    SELECT workspace_id,user_id,role,0,'grant:'||id FROM grants WHERE document='';

CREATE TABLE organization_blocks (
    organization_id TEXT NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id),
    PRIMARY KEY(organization_id,user_id)
) STRICT;

CREATE VIEW workspace_paths AS
    SELECT p.* FROM unblocked_paths p JOIN workspaces w ON w.id=p.workspace_id
    WHERE NOT EXISTS(SELECT 1 FROM organization_blocks b
        WHERE b.organization_id=w.organization_id AND b.user_id=p.user_id);

PRAGMA user_version=8;
