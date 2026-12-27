package migrations

import (
	"io/fs"
	"os"
	"slices"
	"testing"
)

func TestEmbeddedMigrationsMatchDirectory(t *testing.T) {
	embedded, err := fs.Glob(FS, "*.sql")
	if err != nil {
		t.Fatal(err)
	}
	onDisk, err := fs.Glob(os.DirFS("."), "*.sql")
	if err != nil {
		t.Fatal(err)
	}
	slices.Sort(embedded)
	slices.Sort(onDisk)
	if len(embedded) == 0 {
		t.Fatal("no embedded migrations found")
	}
	if !slices.Equal(embedded, onDisk) {
		t.Fatalf("embedded migrations %v do not match directory %v", embedded, onDisk)
	}
}
