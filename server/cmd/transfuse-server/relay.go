package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/logs"
	"github.com/Zedtel-Software/transfuse/server/internal/pushrelay"
)

// runPushRelay is `transfuse-server push-relay`: the service that holds the app's APNs key
// and sends notifications for Transfuse Servers (see README › Push relay).
func runPushRelay(args []string) int {
	fs := flag.NewFlagSet("push-relay", flag.ExitOnError)
	var (
		port       = fs.Int("port", envInt("PORT", 8090), "port")
		bind       = fs.String("bind", env("BIND", ""), "address to listen on")
		configFile = fs.String("config", env("RELAY_CONFIG", ""), "JSON config with several apps and callers (instead of the flags below)")
		apnsKey    = fs.String("apns-key", env("APNS_KEY", ""), "APNs auth key (.p8)")
		apnsKeyID  = fs.String("apns-key-id", env("APNS_KEY_ID", ""), "the key's ID")
		apnsTeamID = fs.String("apns-team-id", env("APNS_TEAM_ID", ""), "Apple Developer team ID")
		apnsTopic  = fs.String("apns-topic", env("APNS_TOPIC", "ca.zedtel.transfuse"), "the app's bundle ID")
		keys       = fs.String("keys", env("RELAY_KEYS", ""), "comma-separated relay keys callers must send (name:key or key); empty = open relay")
		trustProxy = fs.Bool("trust-proxy", envBool("TRUST_PROXY", false), "read callers' addresses from X-Forwarded-For")
		perMinute  = fs.Int("per-caller-per-minute", envInt("RELAY_PER_CALLER_PER_MINUTE", 300), "notifications each caller may send per minute")
		perHour    = fs.Int("per-device-per-hour", envInt("RELAY_PER_DEVICE_PER_HOUR", 120), "notifications each device may get per hour")
		tlsCert    = fs.String("tls-cert", env("TLS_CERT", ""), "serve HTTPS with this certificate")
		tlsKey     = fs.String("tls-key", env("TLS_KEY", ""), "private key for --tls-cert")
		acmeDomain = fs.String("acme-domain", env("ACME_DOMAIN", ""), "serve HTTPS with a Let's Encrypt certificate for this domain")
		acmeEmail  = fs.String("acme-email", env("ACME_EMAIL", ""), "contact address for Let's Encrypt")
		dataDir    = fs.String("data-dir", env("DATA_DIR", "./data"), "where Let's Encrypt certificates are cached")
		debug      = fs.Bool("debug", envBool("DEBUG", false), "log every notification")
	)
	_ = fs.Parse(args)

	level := slog.LevelInfo
	if *debug {
		level = slog.LevelDebug
	}
	log := slog.New(logs.NewHandler(os.Stderr, logs.NewBuffer(100), level))

	cfg, err := relayConfig(*configFile, *apnsKey, *apnsKeyID, *apnsTeamID, *apnsTopic, *keys)
	if err != nil {
		log.Error("push relay", "err", err.Error())
		return 1
	}
	cfg.TrustProxy = cfg.TrustProxy || *trustProxy
	if cfg.Limits.PerCallerPerMinute == 0 {
		cfg.Limits.PerCallerPerMinute = *perMinute
	}
	if cfg.Limits.PerDevicePerHour == 0 {
		cfg.Limits.PerDevicePerHour = *perHour
	}
	relay, err := pushrelay.New(cfg, log)
	if err != nil {
		log.Error("push relay", "err", err.Error())
		return 1
	}
	tlsConfig, err := httpsConfig(config{tlsCert: *tlsCert, tlsKey: *tlsKey, acmeDomain: *acmeDomain, acmeEmail: *acmeEmail, data: *dataDir}, log)
	if err != nil {
		log.Error("push relay", "err", err.Error())
		return 1
	}

	srv := &http.Server{Addr: net.JoinHostPort(*bind, strconv.Itoa(*port)), Handler: relay.Handler(), TLSConfig: tlsConfig,
		ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	errCh := make(chan error, 1)
	go func() {
		log.Info("push relay listening", "addr", srv.Addr, "apps", strings.Join(relay.Topics(), ","), "open", len(cfg.Callers) == 0,
			"https", tlsConfig != nil)
		if len(cfg.Callers) == 0 {
			log.Info("no relay keys: any Transfuse Server may send (rate limited)")
		}
		var err error
		if tlsConfig != nil {
			err = srv.ListenAndServeTLS("", "")
		} else {
			err = srv.ListenAndServe()
		}
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()
	select {
	case err := <-errCh:
		log.Error("push relay stopped", "err", err.Error())
		return 1
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdown)
	return 0
}

// relayConfig reads --config, or builds a one-app config from the flags.
func relayConfig(file, key, keyID, teamID, topic, keys string) (pushrelay.Config, error) {
	if file != "" {
		if key != "" {
			return pushrelay.Config{}, errors.New("use either --config or --apns-key, not both")
		}
		return pushrelay.LoadConfig(file)
	}
	if key == "" {
		return pushrelay.Config{}, errors.New("set --apns-key, --apns-key-id and --apns-team-id (or --config)")
	}
	cfg := pushrelay.Config{Apps: []pushrelay.App{{Topic: topic, KeyFile: key, KeyID: keyID, TeamID: teamID}}}
	for i, k := range strings.Split(keys, ",") {
		if k = strings.TrimSpace(k); k == "" {
			continue
		}
		name, secret, ok := strings.Cut(k, ":")
		if !ok {
			name, secret = fmt.Sprintf("key %d", i+1), k
		}
		if len(secret) < 16 {
			return pushrelay.Config{}, fmt.Errorf("relay key %q is too short (use 16+ random characters)", name)
		}
		cfg.Callers = append(cfg.Callers, pushrelay.Caller{Name: name, Key: secret})
	}
	return cfg, nil
}
