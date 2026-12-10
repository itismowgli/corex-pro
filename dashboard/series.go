package main

import (
	"net/http"
	"strings"
	"sync"
	"time"
)

// Two hours of CPU and memory per service, sampled once a minute, for the
// Metrics tab of a service. Kept in memory: a dashboard restart starts the
// window again, and the reply says how far back it reaches.
const (
	seriesEvery = time.Minute
	seriesKeep  = 120
)

type seriesPoint struct {
	T   int64   `json:"t"`
	CPU float64 `json:"cpu_percent"`
	Mem int64   `json:"mem_bytes"`
}

var (
	seriesMu sync.Mutex
	series   = map[string][]seriesPoint{}
)

// Containers change owner only when one is created, so the map is reused for ten minutes.
var ownerCache ttlCache

// serviceOf maps container names to the compose project that owns them.
func serviceOf() map[string]string {
	return ownerCache.get(10*time.Minute, func() interface{} { return serviceOfUncached() }).(map[string]string)
}

func serviceOfUncached() map[string]string {
	out := map[string]string{}
	text, err := runCmd("docker", "ps", "--format", "{{.Names}}\t{{.Label \"com.docker.compose.project\"}}")
	if err != nil {
		return out
	}
	for _, line := range strings.Split(text, "\n") {
		f := strings.Split(strings.TrimSpace(line), "\t")
		// Containers outside compose map to "", so they read as known.
		if len(f) == 2 {
			out[f[0]] = f[1]
		}
	}
	return out
}

func addSample(now int64, stats map[string]containerRow, owner map[string]string) {
	sum := map[string]seriesPoint{}
	for name, row := range stats {
		svc := owner[name]
		if svc == "" {
			continue
		}
		p := sum[svc]
		p.T, p.CPU, p.Mem = now, p.CPU+row.CPUPercent, p.Mem+row.MemBytes
		sum[svc] = p
	}
	seriesMu.Lock()
	defer seriesMu.Unlock()
	for svc, p := range sum {
		s := append(series[svc], p)
		if len(s) > seriesKeep {
			s = s[len(s)-seriesKeep:]
		}
		series[svc] = s
	}
}

func sampleServiceSeries() {
	for {
		stats, owner := dockerStats(), serviceOf()
		for name := range stats {
			if _, known := owner[name]; !known {
				ownerCache.reset() // a new container: ask again rather than wait ten minutes
				owner = serviceOf()
				break
			}
		}
		addSample(time.Now().Unix(), stats, owner)
		time.Sleep(seriesEvery)
	}
}

// serviceSeriesHandler serves GET /api/service-series/<service>.
func serviceSeriesHandler(w http.ResponseWriter, r *http.Request) {
	svc := strings.TrimPrefix(r.URL.Path, "/api/service-series/")
	if _, ok := serviceLabels[svc]; !ok {
		writeErr(w, http.StatusNotFound, "unknown service: "+svc)
		return
	}
	since := time.Now().Add(-seriesKeep * seriesEvery).Unix()
	pts := []seriesPoint{}
	seriesMu.Lock()
	for _, p := range series[svc] {
		if p.T >= since { // a stopped service keeps its old points, which are not "the last two hours"
			pts = append(pts, p)
		}
	}
	seriesMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]interface{}{"every_s": int(seriesEvery.Seconds()), "points": pts})
}
