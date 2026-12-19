package services

import "testing"

func TestParseRange(t *testing.T) {
	tests := []struct {
		name       string
		header     string
		total      int64
		wantStart  int64
		wantEnd    int64
		wantUnsat  bool
		wantNoSpec bool
	}{
		{name: "no range", header: "", total: 1000, wantNoSpec: true},
		{name: "fixed range", header: "bytes=0-1023", total: 2000, wantStart: 0, wantEnd: 1023},
		{name: "open ended", header: "bytes=1048576-", total: 2000000, wantStart: 1048576, wantEnd: 1999999},
		{name: "suffix", header: "bytes=-1024", total: 2000, wantStart: 976, wantEnd: 1999},
		{name: "suffix larger than file", header: "bytes=-5000", total: 2000, wantStart: 0, wantEnd: 1999},
		{name: "end clamped by total", header: "bytes=1990-9999", total: 2000, wantStart: 1990, wantEnd: 1999},
		{name: "multi range falls back to full", header: "bytes=0-9,20-29", total: 1000, wantNoSpec: true},
		{name: "start out of bounds", header: "bytes=1000-", total: 1000, wantUnsat: true},
		{name: "start greater than end", header: "bytes=500-100", total: 1000, wantUnsat: true},
		{name: "negative start", header: "bytes=-1-5", total: 1000, wantUnsat: true},
		{name: "malformed", header: "bytes=abc-def", total: 1000, wantUnsat: true},
		{name: "wrong unit", header: "items=0-9", total: 1000, wantUnsat: true},
		{name: "empty total", header: "bytes=0-1", total: 0, wantUnsat: true},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			spec, unsat := ParseRange(tt.header, tt.total)
			if unsat != tt.wantUnsat {
				t.Fatalf("unsatisfiable = %v, want %v", unsat, tt.wantUnsat)
			}
			if tt.wantNoSpec {
				if spec != nil {
					t.Fatalf("spec = %+v, want nil", spec)
				}
				return
			}
			if tt.wantUnsat {
				return
			}
			if spec == nil {
				t.Fatal("spec is nil, want parsed range")
			}
			if spec.Start != tt.wantStart || spec.End != tt.wantEnd {
				t.Fatalf("range = %d-%d, want %d-%d", spec.Start, spec.End, tt.wantStart, tt.wantEnd)
			}
			if spec.Length != spec.End-spec.Start+1 {
				t.Fatalf("length = %d, want %d", spec.Length, spec.End-spec.Start+1)
			}
		})
	}
}
