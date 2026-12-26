package agents

import (
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"path"
	"regexp"
	"strings"
	"syscall"
	"time"
)

var (
	label      = regexp.MustCompile(`^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$`)
	globalIPv6 = netip.MustParsePrefix("2000::/3")
	reserved   = [...]netip.Prefix{
		netip.MustParsePrefix("0.0.0.0/8"), netip.MustParsePrefix("100.64.0.0/10"),
		netip.MustParsePrefix("168.63.129.16/32"), netip.MustParsePrefix("192.0.0.0/24"),
		netip.MustParsePrefix("192.0.2.0/24"), netip.MustParsePrefix("192.88.99.0/24"),
		netip.MustParsePrefix("198.18.0.0/15"), netip.MustParsePrefix("198.51.100.0/24"),
		netip.MustParsePrefix("203.0.113.0/24"), netip.MustParsePrefix("240.0.0.0/4"),
		netip.MustParsePrefix("2001::/23"), netip.MustParsePrefix("2001:db8::/32"),
		netip.MustParsePrefix("2002::/16"), netip.MustParsePrefix("3fff::/20"),
	}
)

func publicIP(ip netip.Addr) bool {
	ip = ip.Unmap()
	if !ip.IsGlobalUnicast() || ip.IsPrivate() || ip.Zone() != "" || ip.Is6() && !globalIPv6.Contains(ip) {
		return false
	}
	for _, block := range reserved {
		if block.Contains(ip) {
			return false
		}
	}
	return true
}

// Check every actual dial target, including fallback DNS answers. Neither a
// proxy nor a redirect may change the destination of the Authorization header.
func checkAddress(_, address string, _ syscall.RawConn) error {
	target, err := netip.ParseAddrPort(address)
	if err != nil || target.Port() != 443 || !publicIP(target.Addr()) {
		return ErrModel
	}
	return nil
}

func newHTTPClient() *http.Client {
	return &http.Client{
		Transport: &http.Transport{
			DialContext:  (&net.Dialer{Control: checkAddress, Timeout: 10 * time.Second}).DialContext,
			MaxIdleConns: 16, IdleConnTimeout: time.Minute, MaxResponseHeaderBytes: 64 << 10,
			TLSHandshakeTimeout: 10 * time.Second,
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func BaseURL(raw string) string {
	if len(raw) > 1024 || strings.ContainsAny(raw, "?#%") {
		return ""
	}
	u, err := url.Parse(strings.TrimRight(strings.TrimSpace(raw), "/"))
	if err != nil || u.Scheme != "https" || u.User != nil || u.Hostname() == "" ||
		u.Port() != "" && u.Port() != "443" || strings.HasSuffix(u.Host, ":") ||
		u.Path != "" && path.Clean(u.Path) != u.Path || u.EscapedPath() != u.Path {
		return ""
	}
	u.Path = strings.TrimSuffix(u.Path, "/chat/completions")
	u.Host = strings.ToLower(strings.TrimSuffix(u.Host, ":443"))
	if ip, err := netip.ParseAddr(u.Hostname()); err == nil {
		if !publicIP(ip) {
			return ""
		}
	} else {
		if !strings.Contains(u.Host, ".") || strings.HasSuffix(u.Host, ".localhost") || len(u.Host) > 253 {
			return ""
		}
		for _, part := range strings.Split(u.Host, ".") {
			if !label.MatchString(part) {
				return ""
			}
		}
	}
	return u.String()
}
