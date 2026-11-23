// Command monterrey runs the Monterrey library server.
package main

import (
	"context"
	"errors"
	"io/fs"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"monterrey/server/internal/httpapi"
	"monterrey/server/internal/rwpm"
)

func main() {
	addr := envOr("MONTERREY_LISTEN", ":8080")

	// `monterrey healthcheck` probes the local server; used by the container
	// HEALTHCHECK because the distroless image has no shell or curl.
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		os.Exit(healthcheck(addr))
	}

	log := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: logLevel()}))
	var web fs.FS
	if dir := os.Getenv("MONTERREY_WEB_DIR"); dir != "" {
		web = os.DirFS(dir)
	}

	var pubs http.Handler
	if dir := os.Getenv("MONTERREY_SPIKE_LIBRARY"); dir != "" {
		lib, err := rwpm.NewLibrary(dir)
		if err != nil {
			log.Error("spike library", "err", err)
			os.Exit(1)
		}
		pubs = lib.Handler("/spike/pubs")
		log.Warn("serving dev-only spike library", "dir", dir)
	}

	srv := &http.Server{
		Addr:              addr,
		Handler:           httpapi.New(httpapi.Options{Logger: log, Web: web, Publications: pubs}),
		ReadHeaderTimeout: 10 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	go func() {
		log.Info("listening", "addr", addr, "version", httpapi.Version)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Error("server failed", "err", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		log.Error("shutdown", "err", err)
	}
}

func healthcheck(addr string) int {
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		return 1
	}
	if host == "" || host == "0.0.0.0" || host == "::" {
		host = "127.0.0.1"
	}
	client := http.Client{Timeout: 3 * time.Second}
	res, err := client.Get("http://" + net.JoinHostPort(host, port) + "/healthz")
	if err != nil {
		return 1
	}
	res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}

func envOr(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func logLevel() slog.Level {
	var l slog.Level
	if err := l.UnmarshalText([]byte(envOr("MONTERREY_LOG_LEVEL", "info"))); err != nil {
		return slog.LevelInfo
	}
	return l
}
