package main

import "testing"

func TestAddSampleSumsContainersAndKeepsTwoHours(t *testing.T) {
	series = map[string][]seriesPoint{}
	owner := map[string]string{"immich": "immich", "immich-db": "immich", "stray": ""}
	stats := map[string]containerRow{
		"immich":    {CPUPercent: 10, MemBytes: 100},
		"immich-db": {CPUPercent: 2.5, MemBytes: 50},
		"stray":     {CPUPercent: 99, MemBytes: 1},
	}
	for i := 0; i < seriesKeep+5; i++ {
		addSample(int64(i), stats, owner)
	}
	s := series["immich"]
	if len(s) != seriesKeep {
		t.Fatalf("kept %d points, want %d", len(s), seriesKeep)
	}
	if s[0].T != 5 || s[len(s)-1].CPU != 12.5 || s[len(s)-1].Mem != 150 {
		t.Fatalf("unexpected points: first %+v last %+v", s[0], s[len(s)-1])
	}
	if len(series) != 1 {
		t.Fatalf("a container with no project was kept: %v", series)
	}
}
