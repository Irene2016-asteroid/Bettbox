package profile

// Subscription bodies that are share-link lists instead of Clash YAML.
//
// A tsubasa subscription returns tsubasa:// links, one per line, usually
// base64-wrapped, and panels mix protocols in one list. Importing such a
// body as a profile used to fail YAML validation outright. When (and only
// when) the downloaded content does not validate as a config, this fallback
// converts it:
//
//   - a pure link list (plain or base64) becomes a minimal generated
//     config: the converted proxies, one select group, MATCH rule;
//   - a YAML config with stray share-link lines mixed in keeps its own
//     structure: the link lines are converted, appended to proxies, and
//     added to the first select group.
//
// Valid configs never pass through here, and a conversion that still does
// not validate leaves the original error untouched.

import (
	"regexp"
	"strings"

	"github.com/metacubex/mihomo/common/yaml"
	yamlv3 "go.yaml.in/yaml/v3"
)

var shareLinkLine = regexp.MustCompile(`(?i)^\s*(?:-\s+)?(?:tsubasa|vless|vmess|ssr?|trojan|tuic|anytls|mierus|hysteria2?|hy2|socks5h?|socks|wireguard|wg|masque)://\S+\s*$`)

const generatedGroupName = "节点选择"

// convertLinkListProfile returns a generated/patched config for link-list
// subscription content, or ok=false when the content is not convertible.
func convertLinkListProfile(data []byte) ([]byte, bool) {
	text := string(data)
	var linkLines, restLines []string
	for _, line := range strings.Split(text, "\n") {
		if shareLinkLine.MatchString(line) {
			linkLines = append(linkLines, strings.TrimSpace(line))
		} else {
			restLines = append(restLines, line)
		}
	}
	if len(linkLines) > 0 {
		rest := strings.TrimSpace(strings.Join(restLines, "\n"))
		if rest == "" {
			return generatedLinkConfig(strings.Join(linkLines, "\n"))
		}
		if patched, ok := injectLinkProxies(rest, linkLines); ok {
			return patched, true
		}
		return nil, false
	}
	// No plain link lines: maybe a base64-wrapped list. Only attempt it
	// when the body does not look like YAML config at all, so a broken
	// config keeps its original validation error.
	if strings.Contains(text, "proxies:") || strings.Contains(text, "proxy-groups:") {
		return nil, false
	}
	return generatedLinkConfig(text)
}

func generatedLinkConfig(text string) ([]byte, bool) {
	proxies, _, err := convertShareLinks(text)
	if err != nil || len(proxies) == 0 {
		return nil, false
	}
	names := make([]string, 0, len(proxies))
	used := map[string]bool{}
	for _, proxy := range proxies {
		name, _ := proxy["name"].(string)
		name = uniqueProxyName(name, used)
		proxy["name"] = name
		names = append(names, name)
	}
	config := map[string]any{
		"proxies": proxies,
		"proxy-groups": []map[string]any{
			{"name": generatedGroupName, "type": "select", "proxies": names},
		},
		"rules": []string{"MATCH," + generatedGroupName},
	}
	out, err := yaml.Marshal(config)
	if err != nil {
		return nil, false
	}
	return out, true
}

func mappingValue(mapping *yamlv3.Node, key string) *yamlv3.Node {
	if mapping == nil || mapping.Kind != yamlv3.MappingNode {
		return nil
	}
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		if mapping.Content[i].Value == key {
			return mapping.Content[i+1]
		}
	}
	return nil
}

func setMappingValue(mapping *yamlv3.Node, key string, value *yamlv3.Node) {
	if existing := mappingValue(mapping, key); existing != nil {
		*existing = *value
		return
	}
	mapping.Content = append(mapping.Content,
		&yamlv3.Node{Kind: yamlv3.ScalarNode, Tag: "!!str", Value: key}, value)
}

func scalarNode(value string) *yamlv3.Node {
	return &yamlv3.Node{Kind: yamlv3.ScalarNode, Tag: "!!str", Value: value}
}

// injectLinkProxies converts stray share-link lines found inside a YAML
// config and appends them to proxies plus the first select group.
func injectLinkProxies(configText string, linkLines []string) ([]byte, bool) {
	var doc yamlv3.Node
	if err := yamlv3.Unmarshal([]byte(configText), &doc); err != nil {
		return nil, false
	}
	if len(doc.Content) == 0 || doc.Content[0].Kind != yamlv3.MappingNode {
		return nil, false
	}
	root := doc.Content[0]
	if mappingValue(root, "proxies") == nil && mappingValue(root, "proxy-groups") == nil {
		return nil, false
	}
	converted, _, err := convertShareLinks(strings.Join(linkLines, "\n"))
	if err != nil || len(converted) == 0 {
		return nil, false
	}

	proxiesNode := mappingValue(root, "proxies")
	if proxiesNode == nil || proxiesNode.Kind != yamlv3.SequenceNode {
		proxiesNode = &yamlv3.Node{Kind: yamlv3.SequenceNode, Tag: "!!seq"}
		setMappingValue(root, "proxies", proxiesNode)
	}
	used := map[string]bool{}
	for _, item := range proxiesNode.Content {
		if name := mappingValue(item, "name"); name != nil {
			used[name.Value] = true
		}
	}
	names := make([]string, 0, len(converted))
	for _, proxy := range converted {
		name, _ := proxy["name"].(string)
		name = uniqueProxyName(name, used)
		proxy["name"] = name
		names = append(names, name)
		var node yamlv3.Node
		if err := node.Encode(proxy); err != nil {
			return nil, false
		}
		proxiesNode.Content = append(proxiesNode.Content, &node)
	}

	// Add the new nodes to the first select group so they are reachable;
	// create the group (and a MATCH rule) when the config has none.
	var target *yamlv3.Node
	if groups := mappingValue(root, "proxy-groups"); groups != nil && groups.Kind == yamlv3.SequenceNode {
		for _, group := range groups.Content {
			if kind := mappingValue(group, "type"); kind != nil && strings.EqualFold(kind.Value, "select") {
				target = group
				break
			}
		}
		if target == nil && len(groups.Content) > 0 {
			target = groups.Content[0]
		}
	}
	if target == nil {
		group := &yamlv3.Node{Kind: yamlv3.MappingNode, Tag: "!!map"}
		setMappingValue(group, "name", scalarNode(generatedGroupName))
		setMappingValue(group, "type", scalarNode("select"))
		groups := &yamlv3.Node{Kind: yamlv3.SequenceNode, Tag: "!!seq", Content: []*yamlv3.Node{group}}
		setMappingValue(root, "proxy-groups", groups)
		target = group
		if mappingValue(root, "rules") == nil {
			rules := &yamlv3.Node{Kind: yamlv3.SequenceNode, Tag: "!!seq",
				Content: []*yamlv3.Node{scalarNode("MATCH," + generatedGroupName)}}
			setMappingValue(root, "rules", rules)
		}
	}
	members := mappingValue(target, "proxies")
	if members == nil || members.Kind != yamlv3.SequenceNode {
		members = &yamlv3.Node{Kind: yamlv3.SequenceNode, Tag: "!!seq"}
		setMappingValue(target, "proxies", members)
	}
	present := map[string]bool{}
	for _, member := range members.Content {
		present[member.Value] = true
	}
	for _, name := range names {
		if !present[name] {
			members.Content = append(members.Content, scalarNode(name))
		}
	}

	out, err := yamlv3.Marshal(&doc)
	if err != nil {
		return nil, false
	}
	return out, true
}
