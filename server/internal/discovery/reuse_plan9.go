//go:build !unix && !windows

package discovery

func setReuse(fd uintptr) error { return nil }
