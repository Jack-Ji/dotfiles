package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestEmbeddedPluginBuild(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "editor")
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "editor_plugin_data.go")
	const cmd = `gobuild.Command("run", "./generators/embed_src", "-tags="+tags, "build", "-ldflags="+flags, "-o", output, ".")`
	const other = `gobuild.Command("build", ".")`
	for _, input := range []string{cmd, cmd + "\r\n" + other, other, cmd + "\n" + cmd} {
		if err := os.WriteFile(path, []byte(input), 0o644); err != nil {
			t.Fatal(err)
		}
		want := input
		valid := strings.Count(input, cmd) == 1
		if valid {
			want = strings.Replace(input, `"build",`, `"build", "-buildvcs=false",`, 1)
		}
		for range 2 {
			if err := configurePluginBuild(root); (err == nil) != valid {
				t.Fatalf("unexpected result for %q: %v", input, err)
			}
			if got, err := os.ReadFile(path); err != nil || string(got) != want {
				t.Fatalf("got %q, %v, want %q", got, err, want)
			}
		}
	}
}
