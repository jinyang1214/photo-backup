package services

import "testing"

func TestParseMetadata(t *testing.T) {
	meta, err := ParseMetadata("resourceId ci0wMQ==,sha256 YWJj,filename cGhvdG8uaGVpYw==")
	if err != nil {
		t.Fatalf("ParseMetadata error: %v", err)
	}
	if meta["resourceId"] != "r-01" {
		t.Fatalf("resourceId = %q, want r-01", meta["resourceId"])
	}
	if meta["sha256"] != "abc" {
		t.Fatalf("sha256 = %q, want abc", meta["sha256"])
	}
	if meta["filename"] != "photo.heic" {
		t.Fatalf("filename = %q, want photo.heic", meta["filename"])
	}
}

func TestParseMetadataRejectsInvalidBase64(t *testing.T) {
	if _, err := ParseMetadata("resourceId !!!not-base64"); err == nil {
		t.Fatal("expected error for invalid base64 value")
	}
}

func TestEtagMatches(t *testing.T) {
	etag := `"bbbb"`
	if !etagMatches(`"bbbb"`, etag) {
		t.Fatal("single etag should match")
	}
	if !etagMatches(`"aaaa", "bbbb"`, etag) {
		t.Fatal("etag list should match")
	}
	if !etagMatches(`*`, etag) {
		t.Fatal("wildcard should match")
	}
	if etagMatches(`"cccc"`, etag) {
		t.Fatal("different etag should not match")
	}
	if etagMatches("", etag) {
		t.Fatal("empty header should not match")
	}
}
