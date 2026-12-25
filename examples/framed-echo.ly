import net.common
import net
alias std.relations as relations
relation relations.DoublyLinkedList<Server:clients, Connection:owner> owns
relation relations.DoublyLinkedList<Server:retiring, Connection:retirement> refs
class Connection {
    socket: net.Socket
    slot: i32
    bytes: [u8]
    offset: u64
    writing: bool
    func Connection(self, server: Server, socket: net.Socket) {
        self.socket = socket
        self.slot = -1
        self.bytes = [0u8, 0u8]
        self.offset = 0u64
        self.writing = false
        // Joining clients also sets owner. Destroying the server destroys
        // each remaining client after the server closes its listener.
        server.clients.append(self)
    }
    final func finish(self) {
        let _ = self.socket.close()
    }

    // A peer failure retires only this connection. Never read ahead while
    // its reply is pending: one buffer holds the two-byte header and body.
    func step(self) -> bool {
        let attempt = if self.writing {
            self.socket.send(self.bytes, self.offset)
        } else {
            self.socket.receive(self.bytes, self.offset)
        }
        match attempt {
            Err(problem) => {
                return false
            }
            Ok(transfer) => {
                match transfer {
                    Retry => {
                        return true
                    }
                    End => {
                        return false
                    }
                    Progress(count) => {
                        self.offset = self.offset + count
                    }
                }
            }
        }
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
                    // Keep offset two: the body follows the saved header.
                    self.bytes.resize(2u64 + size)
                    return true
                }
            }
            self.writing = true
        }
        // Both the reply and the next request start at the first header byte.
        self.offset = 0
        return true
    }
}

class Server {
    listener: net.Socket

    func Server(self, listener: net.Socket) {
        self.listener = listener
    }

    final func finish(self) {
        let _ = self.listener.close()
    }

    // Slots belong to this pass only. A full server stops accepting.
    func tick(self, batch: net.WaitSet) -> Result<bool> {
        batch.reset()
        var admission = -1
        if self.clients.get_count() < 16 {
            admission = self.listener.watch(batch, false)?
        }
        for peer in self.clients() {
            peer.slot = peer.socket.watch(batch, peer.writing)?
        }
        let active = batch.wait(5000)?
        if !active {
            return Result<bool>.Ok(false)
        }
        var admit = false
        if admission >= 0 {
            admit = batch.ready(admission)?
        }
        for peer in self.clients() {
            let ready = batch.ready(peer.slot)?
            if ready {
                let keep_open = peer.step()
                if !keep_open {
                    // Set the retirement backlink without changing ownership.
                    self.retiring.append(peer)
                }
            }
        }
        // Finish the traversal before removing members. Accept last so a
        // reused descriptor never inherits the previous socket's readiness.
        // finish closes the socket. Generated cleanup unlinks both ends
        // of clients and retiring, so the next read finds a new head.
        while self.retiring.first != null {
            self.retiring.first!.destroy()
        }
        if admit {
            let accepted = self.listener.accept()?
            if accepted != null {
                let _ = Connection(self, accepted!)
            }
        }
        return Result<bool>.Ok(true)
    }

    func serve(self, batch: net.WaitSet) -> Result<unit> {
        let port = self.listener.local_port()?
        println(port)
        do {
            let active = self.tick(batch)?
        } while active
        return Result<unit>.Ok(())
    }
}

func run() -> Result<unit> {
    let listener = net.listen_local()?
    var status = Status.ok()
    let pending = net.make_wait_set(17, status)
    if pending == null {
        return Result<unit>.Err(status)
    }
    let batch = pending!
    let server = Server(listener)
    // Save the outcome rather than propagating past cleanup on error.
    let outcome = server.serve(batch)
    batch.destroy()
    server.destroy()
    return copy outcome
}

func main() {
    match run() {
        Ok(done) => {}
        Err(problem) => { println(problem.message()) }
    }
}
