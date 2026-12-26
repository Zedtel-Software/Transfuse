//go:build !unix

package discovery

import (
	"os"
	"syscall"
)

var hostname = os.Hostname

// reuseAddress lets the responder share port 5353 with other mDNS software.
func reuseAddress(network, address string, c syscall.RawConn) error {
	var serr error
	err := c.Control(func(fd uintptr) {
		serr = setReuse(fd)
	})
	if err != nil {
		return err
	}
	return serr
}
