package models

import "testing"

func TestIsRequiredType(t *testing.T) {
	required := []string{TypePhoto, TypePairedVideo, TypeVideo}
	optional := []string{
		TypeAlternatePhoto, TypeAudio, TypeFullSizePhoto,
		TypeFullSizePairedVideo, TypeAdjustmentData,
	}
	for _, typ := range required {
		if !IsRequiredType(typ) {
			t.Errorf("%s should be required", typ)
		}
	}
	for _, typ := range optional {
		if IsRequiredType(typ) {
			t.Errorf("%s should be optional", typ)
		}
	}
}
