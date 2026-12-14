package desktop

import (
	"context"
	"fmt"
	"net"
	"sync"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/tunapi"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/version"
)

// sysDNSClient keeps a tunapi connection open while standalone OS System DNS
// is applied so if the desktop process crashes or is killed, tunservice restores
// the host OS DNS on pipe/socket EOF.
type sysDNSClient struct {
	dial func(context.Context) (net.Conn, error)
	mu   sync.Mutex
	conn *tunapi.Conn
}

func newSysDNSClient() *sysDNSClient {
	return &sysDNSClient{dial: tunapi.Dial}
}

func (c *sysDNSClient) apply(servers []string) error {
	c.clearLockedConn()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	raw, err := c.dial(ctx)
	if err != nil {
		return err
	}
	tc := tunapi.NewConn(raw)
	if err := tc.Send(tunapi.Hello(version.Current)); err != nil {
		tc.Close()
		return err
	}
	hello, err := tc.Receive()
	if err != nil {
		tc.Close()
		return err
	}
	if err := tunapi.AsError(hello); err != nil {
		tc.Close()
		return err
	}
	if common := tunapi.Common(hello.Protocol, hello.MinProtocol); common < 4 {
		tc.Close()
		return fmt.Errorf("TUN service protocol %d is older than required version 4 for OS DNS", hello.Protocol)
	}
	if err := tc.Send(tunapi.Message{Type: tunapi.TypeSetDNS, DNSServers: servers}); err != nil {
		tc.Close()
		return err
	}
	rep, err := tc.Receive()
	if err != nil {
		tc.Close()
		return err
	}
	if err := tunapi.AsError(rep); err != nil {
		tc.Close()
		return err
	}

	c.mu.Lock()
	c.conn = tc
	c.mu.Unlock()
	return nil
}

func (c *sysDNSClient) clear() error {
	c.mu.Lock()
	conn := c.conn
	c.conn = nil
	c.mu.Unlock()
	if conn == nil {
		return nil
	}
	defer conn.Close()
	_ = conn.Send(tunapi.Message{Type: tunapi.TypeClearDNS})
	rep, err := conn.Receive()
	if err != nil {
		return err
	}
	return tunapi.AsError(rep)
}

func (c *sysDNSClient) clearLockedConn() {
	_ = c.clear()
}
