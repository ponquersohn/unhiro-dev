package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

const cookieName = "__Host-unhiro_gate"

type credentials struct {
	Username   string
	Password   string
	SessionKey string
}

type gate struct {
	creds      credentials
	upstream   http.Handler
	publicHost string
}

func (g gate) sign(value string) string {
	mac := hmac.New(sha256.New, []byte(g.creds.SessionKey))
	mac.Write([]byte(value))
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func (g gate) session(r *http.Request) bool {
	c, err := r.Cookie(cookieName)
	if err != nil {
		return false
	}
	parts := strings.Split(c.Value, ".")
	if len(parts) != 2 {
		return false
	}
	expiry, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil || expiry <= time.Now().Unix() {
		return false
	}
	return hmac.Equal([]byte(parts[1]), []byte(g.sign(parts[0])))
}

func (g gate) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Never forward credentials or content over a public HTTP connection.
	if r.Header.Get("X-Forwarded-Proto") != "https" {
		http.Redirect(w, r, "https://"+g.publicHost+r.URL.RequestURI(), http.StatusPermanentRedirect)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Strict-Transport-Security", "max-age=31536000")
	user, password, basic := r.BasicAuth()
	u := sha256.Sum256([]byte(user))
	wantU := sha256.Sum256([]byte(g.creds.Username))
	p := sha256.Sum256([]byte(password))
	wantP := sha256.Sum256([]byte(g.creds.Password))
	validBasic := basic && subtle.ConstantTimeCompare(u[:], wantU[:])&subtle.ConstantTimeCompare(p[:], wantP[:]) == 1
	if !validBasic && !g.session(r) {
		w.Header().Set("WWW-Authenticate", `Basic realm="Unhiro dev shared access", charset="UTF-8"`)
		http.Error(w, "Authentication required", http.StatusUnauthorized)
		return
	}
	if validBasic && !g.session(r) {
		expiry := time.Now().Add(8 * time.Hour)
		value := strconv.FormatInt(expiry.Unix(), 10)
		http.SetCookie(w, &http.Cookie{Name: cookieName, Value: value + "." + g.sign(value), Path: "/", Expires: expiry, MaxAge: 28800, Secure: true, HttpOnly: true, SameSite: http.SameSiteStrictMode})
	}
	if basic {
		r.Header.Del("Authorization")
	}
	// Do not disclose the outer gate cookie to the app.
	cookies := r.Cookies()
	r.Header.Del("Cookie")
	for _, c := range cookies {
		if c.Name != cookieName {
			r.AddCookie(c)
		}
	}
	g.upstream.ServeHTTP(w, r)
}

func main() {
	data, err := os.ReadFile("/run/secrets/gate.json")
	if err != nil {
		log.Fatal(err)
	}
	var creds credentials
	if err = json.Unmarshal(data, &creds); err != nil {
		log.Fatal(err)
	}
	if creds.Username == "" || creds.Password == "" || len(creds.SessionKey) < 32 {
		log.Fatal("Missing gate credentials or signing key")
	}
	publicHost := os.Getenv("PUBLIC_HOST")
	upstreamHost := os.Getenv("UPSTREAM_HOST_HEADER")
	upstreamURL := os.Getenv("UPSTREAM_URL")
	if publicHost == "" || upstreamURL == "" {
		log.Fatal("PUBLIC_HOST and UPSTREAM_URL must be set")
	}
	target, err := url.Parse(upstreamURL)
	if err != nil {
		log.Fatal(err)
	}
	if upstreamHost == "" {
		upstreamHost = target.Host
	}
	proxy := httputil.NewSingleHostReverseProxy(target)
	proxy.Director = nil
	proxy.Rewrite = func(req *httputil.ProxyRequest) {
		req.SetURL(target)
		r := req.Out
		r.Header.Set("X-Unhiro-Tunnel", "1")
		// The Vite dev server rejects unknown Host headers; present a local one.
		r.Header.Set("X-Forwarded-Host", publicHost)
		r.Host = upstreamHost
	}
	proxy.ModifyResponse = func(r *http.Response) error { r.Header.Set("Cache-Control", "no-store"); return nil }
	server := &http.Server{Addr: ":8080", Handler: gate{creds, proxy, publicHost}, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 1 << 20}
	log.Printf("Authentication gate listening on :8080, forwarding to %s", upstreamURL)
	log.Fatal(server.ListenAndServe())
}
