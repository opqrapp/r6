package catalog

import (
	"context"
	"database/sql"
	"errors"
)

const MaxAgents = 32

var ErrAgentToken = errors.New("agent token required")

// Settings are only included in the organization administrator's directory.
// A mention never contains credentials, model settings or a prompt.
type Agent struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Revision string `json:"revision"`
	*AgentSettings
}

type AgentSettings struct {
	BaseURL string `json:"baseURL"`
	Model   string `json:"model"`
	Prompt  string `json:"prompt"`
}

func (s *Store) Agents(ctx context.Context, actor, org string, publicOnly bool) ([]Agent, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	var admin, personal bool
	err = tx.QueryRowContext(ctx, `SELECT m.role='admin',o.personal_for_user_id IS NOT NULL
        FROM memberships m JOIN organizations o ON o.id=m.organization_id
        WHERE m.user_id=? AND m.organization_id=?`, actor, org).Scan(&admin, &personal)
	if err != nil {
		return nil, err
	}
	if personal {
		return nil, ErrReadOnly
	}
	includeSettings := admin && !publicOnly
	fields := "id,name,revision"
	if includeSettings {
		fields += ",base_url,model,prompt"
	}
	rows, err := tx.QueryContext(ctx, "SELECT "+fields+` FROM organization_agents
        WHERE organization_id=? ORDER BY name,id LIMIT ?`, org, MaxAgents+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	list := []Agent{}
	for rows.Next() {
		if len(list) >= MaxAgents {
			return nil, ErrLimit
		}
		var a Agent
		dest := []any{&a.ID, &a.Name, &a.Revision}
		if includeSettings {
			a.AgentSettings = &AgentSettings{}
			dest = append(dest, &a.BaseURL, &a.Model, &a.Prompt)
		}
		if err := rows.Scan(dest...); err != nil {
			return nil, err
		}
		list = append(list, a)
	}
	return list, rows.Err()
}

// Recheck membership and the revision selected by the author for each model request.
func (s *Store) AgentForRun(ctx context.Context, actor, org, id, revision string, adminOnly bool) (Agent, []byte, error) {
	a := Agent{AgentSettings: &AgentSettings{}}
	var token []byte
	var admin bool
	err := s.db.QueryRowContext(ctx, `SELECT a.id,a.name,a.revision,a.base_url,a.model,a.prompt,a.sealed_token,m.role='admin'
        FROM organization_agents a JOIN organizations o ON o.id=a.organization_id
        JOIN memberships m ON m.organization_id=a.organization_id
        WHERE m.user_id=? AND a.organization_id=? AND a.id=? AND o.personal_for_user_id IS NULL`, actor, org, id).
		Scan(&a.ID, &a.Name, &a.Revision, &a.BaseURL, &a.Model, &a.Prompt, &token, &admin)
	if err != nil {
		return Agent{}, nil, err
	}
	if adminOnly && !admin {
		return Agent{}, nil, ErrReadOnly
	}
	if a.Revision != revision {
		return Agent{}, nil, ErrConflict
	}
	return a, token, nil
}

// ChangeAgent assigns IDs inside the write transaction. The local seal operation
// binds the token to that ID. An omitted settings object means deletion.
func (s *Store) ChangeAgent(ctx context.Context, actor, org string, a Agent, seal func(string) ([]byte, error)) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := authorizeOrganizationChange(ctx, tx, actor, org, false); err != nil {
		return err
	}
	create := a.ID == ""
	if !create {
		var revision, endpoint string
		err := tx.QueryRowContext(ctx, "SELECT revision,base_url FROM organization_agents WHERE organization_id=? AND id=?", org, a.ID).
			Scan(&revision, &endpoint)
		if err != nil {
			return err
		}
		if revision != a.Revision {
			return ErrConflict
		}
		if a.AgentSettings == nil {
			if _, err := tx.ExecContext(ctx, "DELETE FROM organization_agents WHERE id=?", a.ID); err != nil {
				return err
			}
			return tx.Commit()
		}
		// A saved bearer token must never follow a change of destination.
		if endpoint != a.BaseURL && seal == nil {
			return ErrAgentToken
		}
	}
	if err := saveAgent(ctx, tx, org, a, seal); err != nil {
		return err
	}
	return tx.Commit()
}

func saveAgent(ctx context.Context, tx *sql.Tx, org string, a Agent, seal func(string) ([]byte, error)) error {
	var count int
	var duplicate bool
	err := tx.QueryRowContext(ctx, `SELECT count(*),count(*) FILTER (WHERE name=? AND id<>?)
        FROM organization_agents WHERE organization_id=?`, a.Name, a.ID, org).Scan(&count, &duplicate)
	if err != nil {
		return err
	}
	if duplicate {
		return ErrConflict
	}
	create := a.ID == ""
	if create {
		if count >= MaxAgents {
			return ErrLimit
		}
		if seal == nil {
			return ErrAgentToken
		}
		a.ID, err = newID()
		if err != nil {
			return err
		}
	}
	var token []byte
	if seal != nil {
		token, err = seal(a.ID)
		if err != nil {
			return err
		}
	}
	rev, err := newID()
	if err != nil {
		return err
	}
	if create {
		_, err = tx.ExecContext(ctx, `INSERT INTO organization_agents
            (id,organization_id,revision,name,base_url,model,prompt,sealed_token) VALUES(?,?,?,?,?,?,?,?)`,
			a.ID, org, rev, a.Name, a.BaseURL, a.Model, a.Prompt, token)
	} else {
		_, err = tx.ExecContext(ctx, `UPDATE organization_agents SET revision=?,name=?,base_url=?,model=?,prompt=?,
            sealed_token=coalesce(?,sealed_token) WHERE id=?`, rev, a.Name, a.BaseURL, a.Model, a.Prompt, token, a.ID)
	}
	return err
}
