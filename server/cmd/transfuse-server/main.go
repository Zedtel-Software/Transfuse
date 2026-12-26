// Command transfuse-server is the Transfuse DVR server: it records live TV with ffmpeg,
// finds commercials with Comskip, and serves recordings to the Transfuse apps over HLS.
package main

import (
	"context"
	"crypto/tls"
	"errors"
	"flag"
	"fmt"
	"io/fs"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/api"
	"github.com/Zedtel-Software/transfuse/server/internal/auth"
	"github.com/Zedtel-Software/transfuse/server/internal/certs"
	"github.com/Zedtel-Software/transfuse/server/internal/comskip"
	"github.com/Zedtel-Software/transfuse/server/internal/discovery"
	"github.com/Zedtel-Software/transfuse/server/internal/dvr"
	"github.com/Zedtel-Software/transfuse/server/internal/egress"
	"github.com/Zedtel-Software/transfuse/server/internal/logs"
	"github.com/Zedtel-Software/transfuse/server/internal/push"
	"github.com/Zedtel-Software/transfuse/server/internal/relay"
	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
	"github.com/Zedtel-Software/transfuse/server/web"
	"golang.org/x/crypto/acme/autocert"
)

type targetFlags []string

func (t *targetFlags) String() string     { return strings.Join(*t, ",") }
func (t *targetFlags) Set(v string) error { *t = append(*t, v); return nil }

// env returns the environment variable or a default (flags override both).
func env(key, def string) string {
	if v, ok := os.LookupEnv(key); ok {
		return v
	}
	return def
}

func envInt(key string, def int) int {
	if v, err := strconv.Atoi(os.Getenv(key)); err == nil {
		return v
	}
	return def
}

func envBool(key string, def bool) bool {
	if v, err := strconv.ParseBool(os.Getenv(key)); err == nil {
		return v
	}
	return def
}

// healthcheck asks the local server for its status (Docker HEALTHCHECK; the image has no curl).
func healthcheck() int {
	port := env("PORT", "8000")
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/api/v1/status")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		fmt.Fprintln(os.Stderr, "status", resp.Status)
		return 1
	}
	return 0
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		os.Exit(healthcheck())
	}
	if len(os.Args) > 1 && os.Args[1] == "push-relay" {
		os.Exit(runPushRelay(os.Args[2:]))
	}
	var targets, webhooks targetFlags
	var (
		port          = flag.Int("port", envInt("PORT", 8000), "HTTP port")
		bind          = flag.String("bind", env("BIND", ""), "address to listen on (default all interfaces)")
		recordings    = flag.String("recordings-dir", env("RECORDINGS_DIR", "./recordings"), "where recordings are written (the Local DVR)")
		dataDir       = flag.String("data-dir", env("DATA_DIR", "./data"), "database and exports directory")
		password      = flag.String("password", env("PASSWORD", ""), "require this password (empty: open on your network)")
		tuners        = flag.Int("tuners", envInt("TUNERS", 2), "how many recordings may run at once")
		commercials   = flag.Bool("enable-commercial-detection", envBool("COMMERCIAL_DETECTION", false), "run Comskip on finished recordings")
		comskipPath   = flag.String("comskip", env("COMSKIP", "comskip"), "comskip binary")
		comskipINI    = flag.String("comskip-ini", env("COMSKIP_INI", ""), "comskip.ini to use")
		ffmpegPath    = flag.String("ffmpeg", env("FFMPEG", "ffmpeg"), "ffmpeg binary")
		rclonePath    = flag.String("rclone", env("RCLONE", "rclone"), "rclone binary (for cloud storage targets)")
		paddingBefore = flag.Duration("padding-before", 0, "start recordings this early, e.g. 1m")
		paddingAfter  = flag.Duration("padding-after", 0, "keep recording this long after the end, e.g. 2m")
		name          = flag.String("name", env("SERVER_NAME", hostname()), "name shown in the apps")
		bonjour       = flag.Bool("bonjour", envBool("BONJOUR", true), "advertise the server on the local network so the apps find it")
		tlsCert       = flag.String("tls-cert", env("TLS_CERT", ""), "certificate file for HTTPS (e.g. from tailscale cert); reloaded when renewed")
		tlsKey        = flag.String("tls-key", env("TLS_KEY", ""), "private key file for --tls-cert")
		acmeDomain    = flag.String("acme-domain", env("ACME_DOMAIN", ""), "get a Let's Encrypt certificate for this domain (needs port 443 forwarded to --https-port)")
		acmeEmail     = flag.String("acme-email", env("ACME_EMAIL", ""), "contact address for Let's Encrypt (optional)")
		httpsPort     = flag.Int("https-port", envInt("HTTPS_PORT", 8443), "HTTPS port, used when a certificate is configured")
		publicURL     = flag.String("public-url", env("PUBLIC_URL", ""), "where the apps reach the server away from home, e.g. https://dvr.example.com")
		apnsKey       = flag.String("apns-key", env("APNS_KEY", ""), "APNs auth key (.p8) for push notifications to the apps")
		apnsKeyID     = flag.String("apns-key-id", env("APNS_KEY_ID", ""), "the APNs key's ID")
		apnsTeamID    = flag.String("apns-team-id", env("APNS_TEAM_ID", ""), "the Apple Developer team ID")
		apnsTopic     = flag.String("apns-topic", env("APNS_TOPIC", "ca.zedtel.transfuse"), "the app's bundle ID")
		pushRelay     = flag.String("push-relay", env("PUSH_RELAY", ""), "send push notifications through this relay instead of APNs directly (\"off\" turns off the built-in default)")
		pushRelayKey  = flag.String("push-relay-key", env("PUSH_RELAY_KEY", ""), "bearer key for --push-relay")
		debug         = flag.Bool("debug", envBool("DEBUG", false), "log debug messages")
		showVersion   = flag.Bool("version", false, "print the version and exit")
	)
	flag.Var(&targets, "target", "extra storage target: \"NAS=/mnt/nas/dvr\" or \"Google Drive=rclone:gdrive:Transfuse\" (repeatable)")
	flag.Var(&webhooks, "webhook", "POST recording events as JSON to this URL (repeatable)")
	flag.Parse()
	if v := os.Getenv("WEBHOOKS"); v != "" && len(webhooks) == 0 {
		for _, w := range strings.Split(v, ";") {
			if w = strings.TrimSpace(w); w != "" {
				webhooks = append(webhooks, w)
			}
		}
	}
	if v := os.Getenv("TARGETS"); v != "" && len(targets) == 0 {
		for _, t := range strings.Split(v, ";") {
			if t = strings.TrimSpace(t); t != "" {
				targets = append(targets, t)
			}
		}
	}
	if *showVersion {
		fmt.Println("transfuse-server", api.Version)
		return
	}

	level := slog.LevelInfo
	if *debug {
		level = slog.LevelDebug
	}
	buf := logs.NewBuffer(5000)
	log := slog.New(logs.NewHandler(os.Stderr, buf, level))
	slog.SetDefault(log)

	if err := run(log, buf, config{
		addr: net.JoinHostPort(*bind, strconv.Itoa(*port)), recordings: *recordings, data: *dataDir,
		password: *password, tuners: *tuners, commercials: *commercials, comskip: *comskipPath,
		comskipINI: *comskipINI, ffmpeg: *ffmpegPath, rclone: *rclonePath, targets: targets,
		paddingBefore: *paddingBefore, paddingAfter: *paddingAfter, name: *name, bonjour: *bonjour,
		tlsCert: *tlsCert, tlsKey: *tlsKey, acmeDomain: *acmeDomain, acmeEmail: *acmeEmail, httpsPort: *httpsPort, publicURL: *publicURL,
		apnsKey: *apnsKey, apnsKeyID: *apnsKeyID, apnsTeamID: *apnsTeamID, apnsTopic: *apnsTopic, pushRelay: *pushRelay, pushRelayKey: *pushRelayKey,
		webhooks: webhooks,
	}); err != nil {
		log.Error("server stopped", "err", err.Error())
		os.Exit(1)
	}
}

type config struct {
	addr, recordings, data, password, comskip, comskipINI, ffmpeg, rclone, name string
	tlsCert, tlsKey, acmeDomain, acmeEmail, publicURL                           string
	httpsPort                                                                   int
	tuners                                                                      int
	commercials, bonjour                                                        bool
	targets                                                                     []string
	paddingBefore, paddingAfter                                                 time.Duration
	apnsKey, apnsKeyID, apnsTeamID, apnsTopic, pushRelay, pushRelayKey          string
	webhooks                                                                    []string
}

func run(log *slog.Logger, buf *logs.Buffer, cfg config) error {
	if _, err := exec.LookPath(cfg.ffmpeg); err != nil {
		return fmt.Errorf("ffmpeg not found (%s): install ffmpeg or pass --ffmpeg", cfg.ffmpeg)
	}
	recordings, err := filepath.Abs(cfg.recordings)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(recordings, 0o755); err != nil {
		return err
	}
	st, err := store.Open(cfg.data)
	if err != nil {
		return err
	}
	extra, err := storage.Parse(cfg.targets)
	if err != nil {
		return err
	}
	mgr := &storage.Manager{
		Local:   storage.Target{ID: "local", Name: "Local DVR", Kind: storage.KindLocal, Path: recordings, Active: true},
		Targets: extra,
		Rclone:  cfg.rclone,
	}
	// Storage added from the apps, and where new recordings go.
	for _, t := range st.StorageTargets() {
		if err := mgr.Add(storage.Target{ID: t.ID, Name: t.Name, Kind: storage.Kind(t.Kind), Path: t.Path, Remote: t.Remote, Removable: true}); err != nil {
			log.Warn("skipping stored storage target", "target", t.ID, "err", err.Error())
		}
	}
	if active := st.Settings().ActiveTarget; active != "" {
		if err := mgr.SetActive(active); err != nil {
			log.Warn("the storage new recordings used is gone; using the Local DVR", "target", active)
		}
	}

	// VPN exits: streams routed through an exit are fetched by the relay; ffmpeg reads them
	// from a loopback-only copy of it.
	exits := &egress.Manager{Lookup: st.Exit, Log: log}
	defer exits.Close()
	streamRelay := &relay.Relay{Client: exits.Client, Log: log}
	local, err := relay.StartLocal(streamRelay, store.NewToken())
	if err != nil {
		return err
	}
	defer local.Close(context.Background())

	srv := &api.Server{Name: cfg.name, Store: st, Storage: mgr, Logs: buf, Log: log, Egress: exits, Relay: streamRelay}

	// HTTPS for remote access: certificate files, or Let's Encrypt.
	tlsConfig, err := httpsConfig(cfg, log)
	if err != nil {
		return err
	}
	public, err := publicAddress(cfg)
	if err != nil {
		return err
	}
	srv.PublicURL = public
	if tlsConfig != nil {
		srv.HTTPSPort = cfg.httpsPort
	}

	// Notifications about recordings: APNs (or a relay holding the key) and webhooks.
	sender, err := pushSender(cfg)
	if err != nil {
		return err
	}
	srv.Push = &push.Notifier{Store: st, Sender: sender, Webhooks: cfg.webhooks, ServerName: cfg.name, Log: log}
	if sender != nil || len(cfg.webhooks) > 0 {
		via := "none"
		switch s := sender.(type) {
		case *push.APNs:
			via = "APNs (" + s.Topic + ")"
		case *push.Relay:
			if u, err := url.Parse(s.URL); err == nil {
				via = "relay " + u.Host
			}
		}
		log.Info("notifications on", "push", via, "webhooks", len(cfg.webhooks), "devices", len(st.Devices()))
	}
	engine := dvr.New(dvr.Config{
		Route: func(exit, streamURL string) (string, error) {
			if _, err := st.Exit(exit); err != nil {
				return "", fmt.Errorf("the channel's VPN exit no longer exists")
			}
			if _, err := relay.CheckURL(streamURL); err != nil {
				return "", err
			}
			return local.URL(exit, streamURL), nil
		},
		Tuners: cfg.tuners, DataDir: cfg.data, FFmpeg: cfg.ffmpeg, Commercials: cfg.commercials,
		Detector:         comskip.Detector{FFmpeg: cfg.ffmpeg, Comskip: cfg.comskip, INI: cfg.comskipINI},
		Storage:          mgr,
		Log:              log,
		PaddingBefore:    cfg.paddingBefore,
		PaddingAfter:     cfg.paddingAfter,
		OnRecordingEvent: srv.RecordingChanged,
	}, st)
	srv.Engine = engine
	srv.Auth = auth.New(cfg.password, st)
	admin, err := fs.Sub(web.Files, "dist")
	if err != nil {
		return err
	}
	srv.Web = admin

	if cfg.commercials && !(comskip.Detector{Comskip: cfg.comskip}).Available() {
		log.Warn("commercial detection is enabled but comskip was not found; recordings will have no ad markers", "comskip", cfg.comskip)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	engineDone := make(chan struct{})
	go func() {
		engine.Run(ctx)
		close(engineDone)
	}()

	handler := srv.Handler()
	httpServer := &http.Server{Addr: cfg.addr, Handler: handler, ReadHeaderTimeout: 10 * time.Second}
	errCh := make(chan error, 1)
	go func() {
		log.Info("Transfuse Server listening", "addr", cfg.addr, "recordings", recordings, "tuners", cfg.tuners,
			"password", !srv.Auth.Open(), "commercials", cfg.commercials, "version", api.Version)
		for _, ip := range localAddresses() {
			log.Info("open in a browser on your network", "url", "http://"+net.JoinHostPort(ip, portOf(cfg.addr)))
		}
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()
	var httpsServer *http.Server
	if tlsConfig != nil {
		httpsServer = &http.Server{Addr: net.JoinHostPort(hostOf(cfg.addr), strconv.Itoa(cfg.httpsPort)), Handler: handler,
			TLSConfig: tlsConfig, ReadHeaderTimeout: 10 * time.Second}
		go func() {
			log.Info("HTTPS listening", "addr", httpsServer.Addr, "publicUrl", public)
			if err := httpsServer.ListenAndServeTLS("", ""); err != nil && !errors.Is(err, http.ErrServerClosed) {
				errCh <- err
			}
		}()
	}
	if public != "" && srv.Auth.Open() {
		log.Warn("a public address is set but the server has no password; it will refuse requests from outside your network until you set PASSWORD")
	}

	if cfg.bonjour {
		auth := "open"
		if !srv.Auth.Open() {
			auth = "password"
		}
		port, _ := strconv.Atoi(portOf(cfg.addr))
		advert, err := discovery.Start(discovery.Service{
			Instance: cfg.name, Port: port, Log: log,
			TXT: []string{"txtvers=1", "id=" + st.ServerID(), "version=" + api.Version, "auth=" + auth, "path=/api/v1"},
		})
		if err != nil {
			log.Warn("can't advertise on the local network; add the server in the apps by its address", "err", err.Error())
		} else {
			defer advert.Close()
		}
	}

	select {
	case err := <-errCh:
		stop()
		<-engineDone
		return err
	case <-ctx.Done():
	}
	log.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = httpServer.Shutdown(shutdownCtx)
	if httpsServer != nil {
		_ = httpsServer.Shutdown(shutdownCtx)
	}
	<-engineDone
	return nil
}

func hostname() string {
	h, err := os.Hostname()
	if err != nil || h == "" {
		return "Transfuse Server"
	}
	return h
}

// httpsConfig is the TLS setup for the HTTPS listener, or nil when HTTPS is off.
func httpsConfig(cfg config, log *slog.Logger) (*tls.Config, error) {
	switch {
	case cfg.acmeDomain != "" && cfg.tlsCert != "":
		return nil, errors.New("use either --acme-domain or --tls-cert, not both")
	case cfg.acmeDomain != "":
		m := &autocert.Manager{
			Prompt:     autocert.AcceptTOS,
			Cache:      autocert.DirCache(filepath.Join(cfg.data, "acme")),
			HostPolicy: autocert.HostWhitelist(cfg.acmeDomain),
			Email:      cfg.acmeEmail,
		}
		log.Info("HTTPS with Let's Encrypt", "domain", cfg.acmeDomain, "note", "port 443 on your router must reach --https-port for the certificate check")
		return m.TLSConfig(), nil
	case cfg.tlsCert != "" || cfg.tlsKey != "":
		if cfg.tlsCert == "" || cfg.tlsKey == "" {
			return nil, errors.New("--tls-cert and --tls-key go together")
		}
		files, err := certs.Load(cfg.tlsCert, cfg.tlsKey)
		if err != nil {
			return nil, err
		}
		if left := time.Until(files.Expiry()); left < 14*24*time.Hour {
			log.Warn("the TLS certificate expires soon; renew it (the server picks up the new files)", "expires", files.Expiry().Format(time.RFC3339))
		}
		return &tls.Config{GetCertificate: files.GetCertificate, MinVersion: tls.VersionTLS12}, nil
	}
	return nil, nil
}

// pushSender is APNs with the configured key, the relay, or nil.
func pushSender(cfg config) (push.Sender, error) {
	switch {
	case cfg.apnsKey != "" && cfg.pushRelay != "":
		return nil, errors.New("use either --apns-key or --push-relay, not both")
	case cfg.apnsKey != "":
		return push.NewAPNs(cfg.apnsKey, cfg.apnsKeyID, cfg.apnsTeamID, cfg.apnsTopic)
	case cfg.pushRelay == "off":
		return nil, nil
	case cfg.pushRelay != "":
		if u, err := url.Parse(cfg.pushRelay); err != nil || u.Scheme != "https" {
			return nil, errors.New("--push-relay must be an https:// URL (or \"off\")")
		}
		return &push.Relay{URL: cfg.pushRelay, Key: cfg.pushRelayKey, Topic: cfg.apnsTopic}, nil
	case push.OfficialRelay != "":
		// Builds for the official app send through the publisher's relay by default.
		return &push.Relay{URL: push.OfficialRelay, Key: cfg.pushRelayKey, Topic: cfg.apnsTopic}, nil
	}
	return nil, nil
}

// publicAddress is where the apps reach the server away from home: --public-url, else the
// Let's Encrypt domain.
func publicAddress(cfg config) (string, error) {
	if cfg.publicURL == "" {
		if cfg.acmeDomain != "" {
			return "https://" + cfg.acmeDomain, nil
		}
		return "", nil
	}
	u, err := url.Parse(strings.TrimRight(cfg.publicURL, "/"))
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
		return "", fmt.Errorf("--public-url must look like https://dvr.example.com")
	}
	return u.String(), nil
}

func hostOf(addr string) string {
	h, _, _ := net.SplitHostPort(addr)
	return h
}

func portOf(addr string) string {
	_, p, _ := net.SplitHostPort(addr)
	return p
}

func localAddresses() []string {
	var out []string
	ifaces, _ := net.Interfaces()
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, a := range addrs {
			if ipnet, ok := a.(*net.IPNet); ok && ipnet.IP.To4() != nil {
				out = append(out, ipnet.IP.String())
			}
		}
	}
	return out
}
