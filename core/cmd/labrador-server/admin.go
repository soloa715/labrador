package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"github.com/soloa715/labrador/core/server"
)

// runAdmin handles the offline subcommands. They read the data directory
// directly, need no network or token, and work whether the server runs or
// not:
//
//	labrador-server invite [-data DIR] [-role admin|member|viewer] [-uses N] [-hours N] [-note TEXT]
//	labrador-server token  [-data DIR] [-name TEXT]
//
// In Docker: docker exec labrador-server /labrador-server invite -role admin
func runAdmin(cmd string, args []string) int {
	fs := flag.NewFlagSet(cmd, flag.ContinueOnError)
	data := fs.String("data", env("LABRADOR_DATA", "./labrador-data"), "the server's data directory")
	switch cmd {
	case "invite":
		role := fs.String("role", "admin", "role the invite gives: admin, member or viewer")
		uses := fs.Int("uses", 1, "how many devices can join with it")
		hours := fs.Float64("hours", 24, "hours until it expires (at most 720)")
		note := fs.String("note", "made with labrador-server invite", "note shown in the app's invite list")
		if fs.Parse(args) != nil {
			return 2
		}
		r, err := server.ParseRole(*role)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 2
		}
		inv, code, err := server.OfflineInvite(*data, r, *uses, time.Duration(*hours*float64(time.Hour)), *note)
		if err != nil {
			fmt.Fprintln(os.Stderr, "labrador-server invite:", err)
			return 1
		}
		fmt.Printf("Invite code (%s, %d use(s), until %s):\n\n  %s\n\nIn the Labrador app: Settings, Labrador server, Join with an invite code.\n",
			inv.Role, inv.Uses, inv.Expires.Local().Format("2006-01-02 15:04"), code)
	case "token":
		name := fs.String("name", "Recovery token", "name of the new admin device")
		if fs.Parse(args) != nil {
			return 2
		}
		m, tok, err := server.OfflineAdminToken(*data, *name)
		if err != nil {
			fmt.Fprintln(os.Stderr, "labrador-server token:", err)
			return 1
		}
		fmt.Printf("Admin token for %q (shown once; remove the device in the app when done):\n\n  %s\n\nSend it as the X-Labrador-Token header, or as \"Authorization: Bearer\" to /mcp.\n", m.Name, tok)
	}
	return 0
}

// checkWritable fails early, with the fix, when the data directory can't be
// written (a root-owned Docker volume under the image's nonroot user).
func checkWritable(dir string) error {
	err := os.MkdirAll(dir, 0o700)
	if err == nil {
		var f *os.File
		if f, err = os.CreateTemp(dir, ".write-test-*"); err == nil {
			f.Close()
			_ = os.Remove(f.Name())
			return nil
		}
	}
	if !errors.Is(err, os.ErrPermission) {
		return err
	}
	abs, _ := filepath.Abs(dir)
	uid, gid := os.Getuid(), os.Getgid()
	return fmt.Errorf("can't write to the data directory %s as uid %d: %v\n"+
		"Fix it on the host with:  sudo chown -R %d:%d <the directory or volume mounted at %s>\n"+
		"or run the container as the directory's owner with --user <uid>:<gid>.",
		abs, uid, err, uid, gid, abs)
}
