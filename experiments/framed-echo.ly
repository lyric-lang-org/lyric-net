extern "C" opaque NetWait
extern "C" func lyric_net_wait_create(capacity_hint: i32) -> ptr<NetWait>
extern "C" func lyric_net_wait_free(state: ptr<NetWait>)
extern "C" func lyric_net_watch(state: ptr<NetWait>, fd: i32, writing: i32) -> i32
extern "C" func lyric_net_wait(state: ptr<NetWait>, timeout_ms: i32) -> i32
extern "C" func lyric_net_ready(state: ptr<NetWait>, index: i32) -> i32
extern "C" func lyric_net_wait_reset(state: ptr<NetWait>)
extern "C" func lyric_net_listen_local() -> i64
extern "C" func lyric_net_port(fd: i32) -> i64
extern "C" func lyric_net_accept(listener: i32) -> i64
extern "C" func lyric_net_close(fd: i32) -> i32
extern "C" func lyric_net_receive(fd: i32, bytes: ref [u8], offset: u64) -> i64
extern "C" func lyric_net_send(fd: i32, bytes: [u8], offset: u64) -> i64
alias std.relations as relations
relation relations.DoublyLinkedList<EventLoop:clients, Connection:owner> owns
relation relations.DoublyLinkedList<EventLoop:retiring, Connection:retirement> refs
ffi func close_socket(fd: i32) {
    let _ = lyric_net_close(fd)
}
ffi func release_wait(state: ptr<NetWait>) {
    lyric_net_wait_free(state)
}
class Connection {
    fd: i32
    slot: i32
    bytes: [u8]
    offset: u64
    writing: bool
    func Connection(self, parent_loop: EventLoop, fd: i32) {
        self.fd = fd
        self.slot = -1
        self.bytes = [0u8, 0u8]
        self.offset = 0u64
        self.writing = false
        parent_loop.clients.append(self)
    }
    final func finish(self) {
        close_socket(self.fd)
    }
    ffi func step(self) -> bool {
        let n = if self.writing {
            lyric_net_send(self.fd, self.bytes, self.offset)
        } else {
            lyric_net_receive(self.fd, ref self.bytes, self.offset)
        }
        if n <= 0i64 {
            return n == -1i64
        }
        self.offset = self.offset + (n as u64)
        if self.offset < len(self.bytes) {
            return true
        }
        if self.writing {
            self.bytes.truncate(2)
            self.writing = false
        } else {
            if len(self.bytes) == 2 {
                let size = (self.bytes[0] as u64) * 256u64 + (self.bytes[1] as u64)
                if size != 0 {
                    self.bytes.resize(2u64 + size)
                    return true
                }
            }
            self.writing = true
        }
        self.offset = 0
        return true
    }
}
class EventLoop {
    state: ptr<NetWait>
    listener: i32
    func EventLoop(self, state: ptr<NetWait>, listener: i32) {
        self.state = state
        self.listener = listener
    }
    final func finish(self) {
        close_socket(self.listener)
        release_wait(self.state)
    }
    ffi func tick(self) -> bool {
        lyric_net_wait_reset(self.state)
        var admission = -1
        if self.clients.get_count() < 16 {
            admission = lyric_net_watch(self.state, self.listener, 0)
        }
        for peer in self.clients() {
            peer.slot = lyric_net_watch(self.state, peer.fd, if peer.writing { 1 } else { 0 })
        }
        let count = lyric_net_wait(self.state, 5000)
        if count <= 0 {
            assert(count == 0)
            return false
        }
        for peer in self.clients() {
            if lyric_net_ready(self.state, peer.slot) == 1 && !peer.step() {
                self.retiring.append(peer)
            }
        }
        while self.retiring.first != null {
            self.retiring.first!.destroy()
        }
        if admission >= 0 && lyric_net_ready(self.state, admission) == 1 {
            let fd = lyric_net_accept(self.listener)
            if fd >= 0 {
                let _ = Connection(self, fd as i32)
            }
        }
        return true
    }
}
ffi func main() {
    let listener = lyric_net_listen_local()
    assert(listener >= 0)
    let state = lyric_net_wait_create(17)
    assert(state != null)
    let loop = EventLoop(state, listener as i32)
    println(lyric_net_port(loop.listener))
    while loop.tick() {}
    loop.destroy()
}
