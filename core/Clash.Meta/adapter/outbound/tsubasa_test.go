package outbound

import "testing"

func TestTsubasaObfsForms(t *testing.T) {
	for in, want := range map[string][2]any{"true": {true, ""}, "tls": {true, "tls"}, "none": {true, "none"}, "false": {false, ""}} {
		var o tsubasaObfs
		if err := o.UnmarshalText([]byte(in)); err != nil {
			t.Fatal(in, err)
		}
		if o.Enabled != want[0] || o.Prefix != want[1] {
			t.Fatalf("%s: got %+v", in, o)
		}
	}
	var o tsubasaObfs
	if err := o.UnmarshalText([]byte("bogus")); err == nil {
		t.Fatal("bogus obfs accepted")
	}
}

func TestNewTsubasaValidation(t *testing.T) {
	base := TsubasaOption{Name: "t", Server: "127.0.0.1", Port: 15300, Password: "x"}
	if _, err := NewTsubasa(base); err != nil {
		t.Fatal(err)
	}
	for _, mut := range []func(*TsubasaOption){
		func(o *TsubasaOption) { o.Password = "" },
		func(o *TsubasaOption) { o.Transport = "faketcp" },
		func(o *TsubasaOption) { o.Paths = 99 },
		func(o *TsubasaOption) { o.Look = "tls" },
		func(o *TsubasaOption) { o.ObfsPrefix = "bogus" },
	} {
		o := base
		mut(&o)
		if _, err := NewTsubasa(o); err == nil {
			t.Fatalf("invalid option accepted: %+v", o)
		}
	}
}
