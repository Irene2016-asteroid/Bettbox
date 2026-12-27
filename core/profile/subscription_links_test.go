package profile

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const fakeTsubasaLink = "tsubasa://fake-pass@example.com:15300?obfs=tls&ip=10.9.0.0/24#Tokyo"

func TestParseNodesTsubasaPaste(t *testing.T) {
	proxies, invalid, err := parseNodes(fakeTsubasaLink)
	if err != nil {
		t.Fatal(err)
	}
	if invalid != 0 || len(proxies) != 1 {
		t.Fatalf("proxies=%v invalid=%d", proxies, invalid)
	}
	proxy := proxies[0]
	if proxy["type"] != "tsubasa" || proxy["name"] != "Tokyo" ||
		proxy["server"] != "example.com" || proxy["password"] != "fake-pass" {
		t.Fatalf("proxy = %v", proxy)
	}

	// Mixed paste: a bad tsubasa line is skipped, the good one imports.
	proxies, invalid, err = parseNodes(
		"tsubasa://fake@example.com:15300?transport=faketcp#Bad\n" + fakeTsubasaLink)
	if err != nil || len(proxies) != 1 || invalid != 1 {
		t.Fatalf("mixed: proxies=%v invalid=%d err=%v", proxies, invalid, err)
	}

	// A lone rejected link reports its reason.
	if _, _, err = parseNodes("tsubasa://fake@example.com:15300?transport=faketcp#Bad"); err == nil ||
		!strings.Contains(err.Error(), "faketcp") {
		t.Fatalf("expected faketcp reason, got %v", err)
	}
}

func importToTemp(t *testing.T, content string) string {
	t.Helper()
	dir := t.TempDir()
	source := filepath.Join(dir, "source.yaml")
	output := filepath.Join(dir, "profile.yaml")
	if err := os.WriteFile(source, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	if message := HandleImport(&ImportProfileParams{
		Source: source, Output: output, Validate: true,
	}); message != "" {
		t.Fatalf("import failed: %s", message)
	}
	data, err := os.ReadFile(output)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func TestImportTsubasaLinkListSubscription(t *testing.T) {
	body := fakeTsubasaLink + "\ntsubasa://fake-b@b.example.com#Osaka\n"
	for _, content := range []string{body, base64.StdEncoding.EncodeToString([]byte(body))} {
		out := importToTemp(t, content)
		for _, want := range []string{"type: tsubasa", "Tokyo", "Osaka", generatedGroupName, "MATCH,"} {
			if !strings.Contains(out, want) {
				t.Errorf("generated config missing %q:\n%s", want, out)
			}
		}
		if message := ValidateContent([]byte(out), ""); message != "" {
			t.Errorf("generated config does not validate: %s", message)
		}
	}
}

func TestImportYAMLWithMixedTsubasaLine(t *testing.T) {
	content := `proxies:
  - name: Existing
    type: socks5
    server: 127.0.0.1
    port: 1080
` + fakeTsubasaLink + `
proxy-groups:
  - name: Main
    type: select
    proxies:
      - Existing
rules:
  - MATCH,Main
`
	out := importToTemp(t, content)
	for _, want := range []string{"Existing", "Tokyo", "type: tsubasa"} {
		if !strings.Contains(out, want) {
			t.Errorf("patched config missing %q:\n%s", want, out)
		}
	}
	// Tokyo must be added to the Main group, not just to proxies.
	main := out[strings.Index(out, "Main"):]
	if !strings.Contains(main, "Tokyo") {
		t.Errorf("Tokyo not in Main group:\n%s", out)
	}
	if message := ValidateContent([]byte(out), ""); message != "" {
		t.Errorf("patched config does not validate: %s", message)
	}
}

func TestImportValidConfigUntouched(t *testing.T) {
	content := "proxies:\n  - name: A\n    type: socks5\n    server: 127.0.0.1\n    port: 1080\nproxy-groups:\n  - name: Main\n    type: select\n    proxies: [A]\nrules:\n  - MATCH,Main\n"
	if out := importToTemp(t, content); out != content {
		t.Errorf("valid config was rewritten:\n%s", out)
	}
}
