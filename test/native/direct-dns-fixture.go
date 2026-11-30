// Synthetic, authoritative DNS/DoH receivers for the disposable native guest.
package main

import (
	"encoding/base64"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"syscall"
	"time"
)

const state = "/tmp/mb-direct-dns/"

type resolver struct {
	name string
	last byte
}

func dnsName(name string) []byte {
	var body []byte
	for _, label := range strings.Split(name, ".") {
		body = append(body, byte(len(label)))
		body = append(body, label...)
	}
	return append(body, 0)
}

func record(dst, owner []byte, kind byte, data []byte) []byte {
	dst = append(dst, owner...)
	dst = append(dst, 0, kind, 0, 1, 0, 0, 0, 60, 0, byte(len(data)))
	return append(dst, data...)
}

func (r resolver) lookup(query []byte, peer string) ([]byte, bool) {
	if len(query) < 17 || binary.BigEndian.Uint16(query[4:]) != 1 {
		return nil, false
	}
	var labels []string
	i := 12
	for i < len(query) && query[i] != 0 {
		n := int(query[i])
		i++
		if n > 63 || i+n >= len(query) {
			return nil, false
		}
		labels = append(labels, string(query[i:i+n]))
		i += n
	}
	if i+5 > len(query) {
		return nil, false
	}
	name := strings.ToLower(strings.Join(labels, "."))
	kind := binary.BigEndian.Uint16(query[i+1:])
	_, err := os.Stat(state + r.name + "-down")
	down := err == nil
	log.Printf("RESOLVER %s name=%s type=%d down=%t peer=%s", r.name, name, kind, down, peer)
	if down {
		return nil, true
	}
	resp := append([]byte(nil), query[:i+5]...)
	resp[2], resp[3] = 0x81, 0x80
	clear(resp[6:12])
	if r.name != "reserve" && strings.HasPrefix(name, "nx") {
		resp[3] |= 3
		return resp, false
	}
	if (r.name != "reserve" && strings.HasPrefix(name, "empty")) || (kind != 1 && kind != 28) {
		return resp, false
	}
	owner := []byte{0xc0, 12}
	resp[7] = 1
	if strings.HasPrefix(name, "alias") {
		target := dnsName("local999.fixture.test")
		resp = record(resp, owner, 5, target)
		owner, resp[7] = target, 2
	}
	if kind == 1 {
		address := []byte{198, 18, 0, r.last}
		if r.name == "direct" || r.name == "reserve" {
			if name == "bootstrap.fixture.test" || name == "next-bootstrap.fixture.test" {
				address = []byte{10, 20, 0, 2}
			}
		}
		return record(resp, owner, 1, address), false
	}
	address := net.ParseIP("2001:db8::").To16()
	address[15] = r.last
	return record(resp, owner, 28, address), false
}

func (r resolver) serveDNS(address string) {
	udp, err := net.ListenPacket("udp4", address)
	if err != nil {
		log.Fatal(err)
	}
	tcp, err := net.Listen("tcp4", address)
	if err != nil {
		log.Fatal(err)
	}
	if r.name == "collision" {
		log.Printf("OCCUPIED %s", address)
	}
	go func() {
		for {
			conn, err := tcp.Accept()
			if err != nil {
				log.Fatal(err)
			}
			go r.serveStream(conn)
		}
	}()
	var buf [4096]byte
	for {
		n, peer, err := udp.ReadFrom(buf[:])
		if err != nil {
			log.Fatal(err)
		}
		if answer, _ := r.lookup(buf[:n], peer.String()); answer != nil {
			_, _ = udp.WriteTo(answer, peer)
		}
	}
}

func (r resolver) serveStream(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(4 * time.Second))
	var buf [4096]byte
	if _, err := io.ReadFull(conn, buf[:2]); err != nil {
		return
	}
	n := binary.BigEndian.Uint16(buf[:2])
	if int(n) > len(buf) {
		return
	}
	if _, err := io.ReadFull(conn, buf[:n]); err != nil {
		return
	}
	if answer, _ := r.lookup(buf[:n], conn.RemoteAddr().String()); answer != nil {
		_, _ = conn.Write(binary.BigEndian.AppendUint16(nil, uint16(len(answer))))
		_, _ = conn.Write(answer)
	}
}

func (r resolver) serveHTTP(w http.ResponseWriter, req *http.Request) {
	if req.URL.Path == "/health" {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if req.URL.Path != "/dns-query" {
		http.NotFound(w, req)
		return
	}
	var query []byte
	var err error
	switch req.Method {
	case http.MethodGet:
		query, err = base64.RawURLEncoding.DecodeString(req.URL.Query().Get("dns"))
	case http.MethodPost:
		query, err = io.ReadAll(io.LimitReader(req.Body, 4096))
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	if err != nil {
		http.Error(w, "invalid request", http.StatusBadRequest)
		return
	}
	answer, down := r.lookup(query, req.RemoteAddr)
	if down {
		http.Error(w, "synthetic outage", http.StatusServiceUnavailable)
		return
	}
	if answer == nil {
		http.Error(w, "invalid DNS query", http.StatusBadRequest)
		return
	}
	w.Header().Set("Content-Type", "application/dns-message")
	_, _ = w.Write(answer)
}

func (r resolver) serveTLS(address string) {
	server := &http.Server{Addr: address, Handler: http.HandlerFunc(r.serveHTTP), ReadHeaderTimeout: 3 * time.Second}
	log.Fatal(server.ListenAndServeTLS(state+"ca.pem", state+"key.pem"))
}

func checkRelays(nonRoot bool) {
	if nonRoot {
		if err := syscall.Setgid(65534); err != nil {
			log.Fatal(err)
		}
		if err := syscall.Setuid(65534); err != nil {
			log.Fatal(err)
		}
	}
	for _, addr := range []string{"127.0.0.1:15354", "127.0.0.1:15355"} {
		conn, err := net.DialTimeout("tcp4", addr, time.Second)
		if conn != nil {
			_ = conn.Close()
		}
		if (err != nil) != nonRoot {
			log.Fatalf("unexpected relay access to %s for uid %d: %v", addr, os.Geteuid(), err)
		}
	}
}

func main() {
	if len(os.Args) == 2 && (os.Args[1] == "relay-root" || os.Args[1] == "relay-unprivileged") {
		checkRelays(os.Args[1] == "relay-unprivileged")
		return
	}
	if len(os.Args) == 3 && os.Args[1] == "occupy" {
		// Real conflicting TCP+UDP listener, held until the harness terminates us.
		go (resolver{"collision", 9}).serveDNS("0.0.0.0:" + os.Args[2])
		<-time.After(45 * time.Second)
		return
	}
	if len(os.Args) != 1 {
		log.Fatal("usage: fixture [occupy port]")
	}
	go (resolver{"direct", 2}).serveDNS("198.18.0.2:53")
	go (resolver{"reserve", 3}).serveDNS("198.18.0.3:53")
	go (resolver{"corporate", 4}).serveDNS("8.8.4.4:53")
	go (resolver{"doh", 5}).serveTLS("198.18.0.5:18445")
	go (resolver{"doh-backup", 8}).serveTLS("8.8.8.8:443")
	fmt.Println("DNS fixture starting")
	<-time.After(160 * time.Second)
}
