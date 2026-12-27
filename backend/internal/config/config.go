// Package config reads process configuration from the environment once at
// startup. Handlers and services receive the values they need through their
// constructors instead of reading the environment themselves.
package config

import (
	"os"
	"strings"
)

// Config is the full runtime configuration for the API process.
type Config struct {
	ListenAddr         string
	DatabaseURL        string
	MigrationsDir      string
	TrustProxy         bool
	PublicBaseURL      string
	AdminToken         string
	ResendAPIKey       string
	ResendFrom         string
	SMTPFrom           string
	SMTPHost           string
	SMTPPort           string
	SMTPUsername       string
	SMTPPassword       string
	FCMCredentialsFile string
	S3Endpoint         string
	S3Region           string
	S3Bucket           string
	AWSAccessKeyID     string
	AWSSecretAccessKey string
}

// Load reads configuration from the process environment. Empty optional
// values disable the corresponding feature.
func Load() Config {
	resendKey := os.Getenv("RESEND_API_KEY")
	from := os.Getenv("RESEND_FROM")
	if resendKey == "" {
		from = os.Getenv("SMTP_FROM")
	}
	endpoint := strings.TrimSpace(os.Getenv("S3_ENDPOINT"))
	if endpoint == "" {
		endpoint = strings.TrimSpace(os.Getenv("AWS_ENDPOINT_URL_S3"))
	}
	region := strings.TrimSpace(os.Getenv("S3_REGION"))
	if region == "" {
		region = strings.TrimSpace(os.Getenv("AWS_REGION"))
	}
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	return Config{
		ListenAddr:         addr,
		DatabaseURL:        os.Getenv("DATABASE_URL"),
		MigrationsDir:      os.Getenv("MIGRATIONS_DIR"),
		TrustProxy:         os.Getenv("TRUST_PROXY") == "1",
		PublicBaseURL:      strings.TrimRight(strings.TrimSpace(os.Getenv("PUBLIC_BASE_URL")), "/"),
		AdminToken:         strings.TrimSpace(os.Getenv("ADMIN_TOKEN")),
		ResendAPIKey:       resendKey,
		ResendFrom:         from,
		SMTPFrom:           os.Getenv("SMTP_FROM"),
		SMTPHost:           os.Getenv("SMTP_HOST"),
		SMTPPort:           os.Getenv("SMTP_PORT"),
		SMTPUsername:       os.Getenv("SMTP_USERNAME"),
		SMTPPassword:       os.Getenv("SMTP_PASSWORD"),
		FCMCredentialsFile: strings.TrimSpace(os.Getenv("FCM_CREDENTIALS_FILE")),
		S3Endpoint:         endpoint,
		S3Region:           region,
		S3Bucket:           strings.TrimSpace(os.Getenv("S3_BUCKET")),
		AWSAccessKeyID:     strings.TrimSpace(os.Getenv("AWS_ACCESS_KEY_ID")),
		AWSSecretAccessKey: strings.TrimSpace(os.Getenv("AWS_SECRET_ACCESS_KEY")),
	}
}
