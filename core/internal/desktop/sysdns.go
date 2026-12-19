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
	raw  net.Conn
}

func newSysDNSClient() *sysDNSClient {
	return &sysDNSClient{dial: tunapi.Dial}
}

func (c *sysDNSClient) apply(servers []string) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.clearLocked()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	raw, err := c.dial(ctx)
	if err != nil {
		return err
	}
	_ = raw.SetDeadline(time.Now().Add(5 * time.Second))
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
	_ = raw.SetDeadline(time.Time{})

	c.conn = tc
	c.raw = raw
	return nil
}

func (c *sysDNSClient) clear() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.clearLocked()
}

func (c *sysDNSClient) clearLocked() error {
	conn, raw := c.conn, c.raw
	c.conn = nil
	c.raw = nil
	if conn == nil {
		return nil
	}
	defer conn.Close()
	if raw != nil {
		_ = raw.SetDeadline(time.Now().Add(5 * time.Second))
	}
	if err := conn.Send(tunapi.Message{Type: tunapi.TypeClearDNS}); err != nil {
		return err
	}
	rep, err := conn.Receive()
	if err != nil {
		return err
	}
	return tunapi.AsError(rep)
}
