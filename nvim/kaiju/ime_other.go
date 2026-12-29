//go:build !linux || android

package inkstone

func openIME() inputMethod { return nil }
