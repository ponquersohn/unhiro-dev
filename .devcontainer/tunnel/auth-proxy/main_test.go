package main

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"
)

func TestGate(t *testing.T) {
	g := gate{creds: credentials{"friends", "a-long-random-password-for-testing", "a-long-random-signing-key-for-testing"}, publicHost: "example.test", upstream: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, _, basic := r.BasicAuth(); basic {
			t.Error("basic credentials leaked to upstream")
		}
		if _, err := r.Cookie(cookieName); err == nil {
			t.Error("session cookie leaked to upstream")
		}
		w.Header().Set("Seen-Authorization", r.Header.Get("Authorization"))
		w.WriteHeader(204)
	})}
	for _, path := range []string{"/", "/ui/login", "/api/v2/self", "/ui/assets/index.js", "/anything"} {
		r := httptest.NewRequest("GET", path, nil)
		r.Header.Set("X-Forwarded-Proto", "https")
		w := httptest.NewRecorder()
		g.ServeHTTP(w, r)
		if w.Code != 401 {
			t.Fatalf("unauthenticated %s: %d", path, w.Code)
		}
	}
	r := httptest.NewRequest("GET", "/", nil)
	r.Header.Set("X-Forwarded-Proto", "https")
	r.SetBasicAuth("friends", g.creds.Password)
	w := httptest.NewRecorder()
	g.ServeHTTP(w, r)
	if w.Code != 204 {
		t.Fatal(w.Code)
	}
	c := w.Result().Cookies()[0]
	if !c.Secure || !c.HttpOnly || c.Path != "/" || c.SameSite != http.SameSiteStrictMode {
		t.Fatal("unsafe cookie")
	}
	r = httptest.NewRequest("GET", "/api/v2/self", nil)
	r.Header.Set("X-Forwarded-Proto", "https")
	r.Header.Set("Authorization", "Bearer app-token")
	r.AddCookie(c)
	w = httptest.NewRecorder()
	g.ServeHTTP(w, r)
	if w.Code != 204 || w.Header().Get("Seen-Authorization") != "Bearer app-token" {
		t.Fatal("app token lost")
	}
	for _, value := range []string{c.Value + "x", "9999999999.invalid", strconv.FormatInt(time.Now().Add(-time.Hour).Unix(), 10)} {
		if value[0] != '9' && value[len(value)-1] != 'x' {
			value += "." + g.sign(value)
		}
		r = httptest.NewRequest("GET", "/", nil)
		r.Header.Set("X-Forwarded-Proto", "https")
		r.AddCookie(&http.Cookie{Name: cookieName, Value: value})
		w = httptest.NewRecorder()
		g.ServeHTTP(w, r)
		if w.Code != 401 {
			t.Fatal("invalid session accepted")
		}
	}
	r = httptest.NewRequest("GET", "/ui/login", nil)
	r.SetBasicAuth("friends", g.creds.Password)
	w = httptest.NewRecorder()
	g.ServeHTTP(w, r)
	if w.Code != 308 || len(w.Result().Cookies()) != 0 {
		t.Fatal("HTTP must redirect without session")
	}
}
