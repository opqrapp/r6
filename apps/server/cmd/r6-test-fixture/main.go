// This separate CLI prepares isolated test data. It is never linked into r6-server.
package main

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"flag"
	"log"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"time"

	"r6/server/internal/catalog"
)

func main() {
	data := flag.String("data", "", "disposable server root")
	token := flag.String("token", "", "test session")
	account := flag.String("account", "A", "test account")
	workspace := flag.String("workspace", "", "optional workspace ID")
	organization := flag.String("organization", "", "join an existing test organization")
	flag.Parse()
	id := regexp.MustCompile(`^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$`)
	if *data == "" || !regexp.MustCompile(`^[!-~]{32,128}$`).MatchString(*token) ||
		!regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`).MatchString(*account) ||
		(*workspace != "" && !id.MatchString(*workspace)) ||
		(*organization != "" && !id.MatchString(*organization)) {
		log.Fatal("invalid fixture arguments")
	}
	if err := seed(*data, *account, *token, *workspace, *organization); err != nil {
		log.Fatal(err)
	}
}

func seed(data, account, token, workspace, organization string) error {
	ctx := context.Background()
	store, err := catalog.Open(data)
	if err != nil {
		return err
	}
	defer store.Close()
	path, err := filepath.Abs(filepath.Join(data, "v2", "catalog.sqlite"))
	if err != nil {
		return err
	}
	dsn := url.URL{Scheme: "file", Path: path, RawQuery: "_txlock=immediate&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)"}
	db, err := sql.Open("sqlite", dsn.String())
	if err != nil {
		return err
	}
	defer db.Close()
	var real int
	if err := db.QueryRow("SELECT count(*) FROM users WHERE google_sub NOT LIKE 'test-fixture-%'").Scan(&real); err != nil {
		return err
	}
	if real != 0 {
		return errors.New("use an isolated fixture directory")
	}
	sub := "test-fixture-" + account
	now := time.Now()
	user, err := store.Authenticate(ctx, token, now)
	if errors.Is(err, sql.ErrNoRows) {
		user, err = store.Login(ctx, sub, account+"@example.invalid", token, now, now.Add(time.Hour))
	}
	if err != nil {
		return err
	}
	digest := sha256.Sum256([]byte(token))
	var match int
	if err = db.QueryRow("SELECT 1 FROM users u JOIN sessions s ON u.id=s.user_id WHERE u.google_sub=? AND s.token_digest=?", sub, digest[:]).Scan(&match); err != nil {
		return err
	}
	if organization != "" {
		_, err = db.Exec(`INSERT INTO memberships(user_id,organization_id,role)
			VALUES(?,?,'admin') ON CONFLICT DO NOTHING`, user, organization)
		if err != nil {
			return err
		}
	}
	profile, err := store.Profile(ctx, user)
	if err != nil {
		return err
	}
	if workspace != "" {
		_, err = db.Exec(`INSERT INTO workspaces(id,organization_id,name,registered_by,request_id)
            VALUES(?,?,'시험',?,?) ON CONFLICT(id) DO NOTHING`, workspace, profile.PersonalOrganizationID, user, workspace)
		if err != nil {
			return err
		}
		if _, err = store.Workspace(ctx, user, workspace); err != nil {
			return err
		}
	}
	return json.MarshalWrite(os.Stdout, profile)
}
