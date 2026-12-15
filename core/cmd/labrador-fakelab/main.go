// Command labrador-fakelab runs a pretend homelab (control server, a tailnet
// service and a WireGuard service) for trying the app without a real lab.
// It prints the control URL and a WireGuard config, and with -env writes
// them as shell variables for scripts.
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"strings"
	"time"

	"github.com/soloa715/labrador/core/fakelab"
)

func main() {
	envFile := flag.String("env", "", "write CONTROL_URL and WG_CONFIG_B64 to this file")
	flag.Parse()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	lab, err := fakelab.Start(ctx, nil)
	cancel()
	if err != nil {
		log.Fatal(err)
	}
	defer lab.Close()
	fmt.Printf("control server: %s\n", lab.ControlURL)
	fmt.Printf("tailnet service: http://sonarr:8989  (http://sonarr.%s:8989, http://%s:8989)\n", fakelab.MagicDNS, lab.SonarrIP)
	fmt.Printf("WireGuard service: http://10.99.0.1:8096\n\nWireGuard config:\n%s\n", lab.WireGuardClientConfig)
	if *envFile != "" {
		var b strings.Builder
		fmt.Fprintf(&b, "CONTROL_URL=%s\nWG_CONFIG=%q\n", lab.ControlURL, lab.WireGuardClientConfig)
		if err := os.WriteFile(*envFile, []byte(b.String()), 0o600); err != nil {
			log.Fatal(err)
		}
	}
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt)
	<-sig
}
