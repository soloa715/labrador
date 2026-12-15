package engine

import (
	"context"
	"sort"
	"sync"
	"time"
)

// scanWorkers bounds concurrent dials so a scan doesn't flood a WireGuard
// tunnel or a phone's connection table.
const scanWorkers = 48

// Scan dials each "host:port" in targets through the router (so tailnet
// names, WireGuard addresses and LAN hosts all work) and returns the ones
// that accept a TCP connection, sorted. Discovery uses it before it asks
// open ports what service they are.
func (e *Engine) Scan(ctx context.Context, targets []string, perDial time.Duration) []string {
	jobs := make(chan string)
	var (
		mu   sync.Mutex
		open = []string{}
		wg   sync.WaitGroup
	)
	for range min(scanWorkers, len(targets)) {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for t := range jobs {
				dctx, cancel := context.WithTimeout(ctx, perDial)
				c, err := e.router.DialContext(dctx, "tcp", t)
				cancel()
				if err != nil {
					continue
				}
				c.Close()
				mu.Lock()
				open = append(open, t)
				mu.Unlock()
			}
		}()
	}
	seen := map[string]bool{}
feed:
	for _, t := range targets {
		if seen[t] {
			continue
		}
		seen[t] = true
		select {
		case jobs <- t:
		case <-ctx.Done():
			break feed
		}
	}
	close(jobs)
	wg.Wait()
	sort.Strings(open)
	return open
}
