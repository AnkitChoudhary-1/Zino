// Package migrations embeds the ordered SQL schema migrations so the API
// binary can apply them without a migrations directory on disk.
package migrations

import "embed"

// FS contains every migration SQL file at the package root.
//
//go:embed *.sql
var FS embed.FS
