package main

import "testing"

// Keep the same destinations in Editor/links_tests.blood.
func TestExplicitLinkTargets(t *testing.T) {
	for _, href := range []string{
		"https://example.org/", "HTTP://봄.한국:65535/회의", "https://%EB%B4%84.한국/",
		"https://example.org/%65?q=%20#%41", "https://[::1]:80", "http://[fe80::1%25en0]/",
		"dotbeam-local:12345678-1234-4abc-89ab-0123456789ab",
	} {
		if !validInlineLink(href) {
			t.Errorf("rejected %q", href)
		}
	}
	for _, href := range []string{
		"https://%65xample.org/", "https://a%2Eb/", "https://a%2Fb", "https://a^b/",
		"https://bad|host/", "https://a[b/", "https://[wrong]/", "https://[127.0.0.1]/",
		"https://a:0", "https://a:65536", "https://a:+80", "https://a/?v=%", "https://user@host/",
		"file:///tmp", "dotbeam-local:12345678-1234-4ABC-89AB-0123456789AB",
	} {
		if validInlineLink(href) {
			t.Errorf("accepted %q", href)
		}
	}
}
