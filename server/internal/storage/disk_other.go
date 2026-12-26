//go:build !(linux || darwin || freebsd)

package storage

func diskSpace(path string) (free, total uint64, err error) { return 0, 0, nil }
