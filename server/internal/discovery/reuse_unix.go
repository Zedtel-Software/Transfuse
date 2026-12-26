//go:build unix

package discovery

import (
	"os"
	"syscall"

	"golang.org/x/sys/unix"
)

var hostname = os.Hostname

// reuseAddress lets the responder share port 5353 with the system's own mDNS daemon.
func reuseAddress(network, address string, c syscall.RawConn) error {
	var serr error
	err := c.Control(func(fd uintptr) {
		if serr = unix.SetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_REUSEADDR, 1); serr != nil {
			return
		}
		serr = unix.SetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_REUSEPORT, 1)
	})
	if err != nil {
		return err
	}
	return serr
}
