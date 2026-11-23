// Package httpapi wires the HTTP routes for the Monterrey server.
package httpapi

import (
	"encoding/json"
	"io/fs"
	"log/slog"
	"net/http"
	"time"
)

// Version is overridden at build time with -ldflags "-X monterrey/server/internal/httpapi.Version=...".
var Version = "dev"

// APIVersion is bumped on breaking API changes; clients compare it on connect.
const APIVersion = 1

type Options struct {
	Logger *slog.Logger
	// Web holds the built web app (index.html at its root). May be nil in development.
	Web fs.FS
	// Publications, when set, is mounted at /spike/pubs/ (dev-only RWPM harness, spike S0.3.2).
	Publications http.Handler
}

// New returns the root handler.
func New(opts Options) http.Handler {
	if opts.Logger == nil {
		opts.Logger = slog.Default()
	}
	mux := http.NewServeMux()

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("ok"))
	})

	mux.HandleFunc("GET /api/info", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{
			"service":    "monterrey",
			"version":    Version,
			"apiVersion": APIVersion,
		})
	})

	if opts.Publications != nil {
		mux.Handle("GET /spike/pubs/", opts.Publications)
	}

	if opts.Web != nil {
		mux.Handle("GET /", spaHandler(opts.Web))
	}

	return logRequests(opts.Logger, mux)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// spaHandler serves static files and falls back to index.html for client-side routes.
func spaHandler(web fs.FS) http.Handler {
	files := http.FileServerFS(web)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		p := r.URL.Path
		if p != "/" {
			if _, err := fs.Stat(web, p[1:]); err != nil {
				r = r.Clone(r.Context())
				r.URL.Path = "/"
			}
		}
		files.ServeHTTP(w, r)
	})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (s *statusRecorder) WriteHeader(code int) {
	s.status = code
	s.ResponseWriter.WriteHeader(code)
}

func logRequests(log *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		if r.URL.Path == "/healthz" {
			return
		}
		log.Info("request", "method", r.Method, "path", r.URL.Path, "status", rec.status, "dur", time.Since(start))
	})
}
