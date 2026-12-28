package main

import (
	"context"
	"errors"
	"io/fs"
	"log/slog"
	"net/http"
	"os"
	"time"

	"social-app/backend/internal/auth"
	"social-app/backend/internal/config"
	"social-app/backend/internal/db"
	"social-app/backend/internal/httpapi"
	"social-app/backend/internal/media"
	"social-app/backend/internal/push"
	"social-app/backend/internal/realtime"
	"social-app/backend/internal/social"
	"social-app/backend/migrations"
)

// version and commit are injected into release builds with -ldflags.
var (
	version = "dev"
	commit  = "unknown"
)

func main() {
	cfg := config.Load()
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	events := realtime.NewHub()

	var pushClient *push.Client
	if fcm, ok, err := push.NewFromFile(cfg.FCMCredentialsFile); err != nil {
		logger.Error("fcm configuration invalid", "error", err)
		os.Exit(1)
	} else if ok {
		pushClient = fcm
		logger.Info("fcm push notifications enabled")
	} else {
		logger.Warn("fcm not configured; off-app push notifications disabled")
	}

	mailer := auth.Mailer{
		APIKey:   cfg.ResendAPIKey,
		From:     cfg.ResendFrom,
		Host:     cfg.SMTPHost,
		Port:     cfg.SMTPPort,
		Username: cfg.SMTPUsername,
		Password: cfg.SMTPPassword,
	}

	var (
		pinger    httpapi.Pinger
		authSvc   *auth.Service
		socialSvc *social.Service
	)
	if cfg.DatabaseURL != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		pool, err := db.Open(ctx, cfg.DatabaseURL)
		cancel()
		if err != nil {
			logger.Error("database unavailable")
			os.Exit(1)
		}
		var migrationFS fs.FS = migrations.FS
		if cfg.MigrationsDir != "" {
			migrationFS = os.DirFS(cfg.MigrationsDir)
		}
		ctx, cancel = context.WithTimeout(context.Background(), 30*time.Second)
		if err = db.Migrate(ctx, pool, migrationFS); err != nil {
			cancel()
			pool.Close()
			logger.Error("migration failed")
			os.Exit(1)
		}
		cancel()
		pinger = pool
		authSvc = &auth.Service{DB: pool}
		socialSvc = &social.Service{DB: pool, Log: logger}
		listenCtx, listenCancel := context.WithCancel(context.Background())
		defer listenCancel()
		events.AttachDB(listenCtx, pool, logger)
		mediaCtx, mediaCancel := context.WithTimeout(context.Background(), 10*time.Second)
		mediaStore, configured, mediaErr := media.NewU3(mediaCtx, media.Options{
			Endpoint:  cfg.S3Endpoint,
			Region:    cfg.S3Region,
			Bucket:    cfg.S3Bucket,
			AccessKey: cfg.AWSAccessKeyID,
			SecretKey: cfg.AWSSecretAccessKey,
		})
		mediaCancel()
		if mediaErr != nil {
			pool.Close()
			logger.Error("media storage unavailable")
			os.Exit(1)
		}
		if configured {
			socialSvc.Media = mediaStore
		} else {
			logger.Warn("media storage not configured; posting images is disabled")
		}
		defer pool.Close()
	}

	if socialSvc != nil {
		go func() {
			ticker := time.NewTicker(15 * time.Minute)
			defer ticker.Stop()
			for range ticker.C {
				ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
				if n, err := socialSvc.CleanupExpiredStories(ctx); err != nil {
					logger.Error("story cleanup failed")
				} else if n > 0 {
					logger.Info("expired stories cleaned up", "count", n)
				}
				cancel()
			}
		}()
	}

	if authSvc != nil {
		// Keep auth_rate_limits, sessions, access tokens, and challenges bounded.
		// Run once at startup so tables that grew before pruning shipped shrink
		// immediately, then hourly.
		go func() {
			prune := func() {
				ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
				defer cancel()
				if err := authSvc.PruneExpired(ctx); err != nil {
					logger.Error("auth cleanup failed")
				}
				if socialSvc != nil && socialSvc.PruneReceipts(ctx) != nil {
					logger.Error("delivery receipt cleanup failed")
				}
			}
			prune()
			ticker := time.NewTicker(time.Hour)
			defer ticker.Stop()
			for range ticker.C {
				prune()
			}
		}()
	}

	handler := httpapi.New(httpapi.Deps{
		Logger:        logger,
		DB:            pinger,
		Auth:          authSvc,
		Social:        socialSvc,
		Events:        events,
		Push:          pushClient,
		Mailer:        mailer,
		TrustProxy:    cfg.TrustProxy,
		PublicBaseURL: cfg.PublicBaseURL,
		AdminToken:    cfg.AdminToken,
		Version:       version,
		Commit:        commit,
	}).Handler()

	server := &http.Server{Addr: cfg.ListenAddr, Handler: handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10}
	logger.Info("api listening", "addr", cfg.ListenAddr)
	if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		logger.Error("server stopped", "error", err)
		os.Exit(1)
	}
}
