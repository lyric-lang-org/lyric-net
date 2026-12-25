package net

// Only meaningful while the descriptor is open.
enum SocketRole { Listening; Connecting; Connected }

// Counted handles share one socket, not copies of the OS descriptor.
pub value class Socket {
    private descriptor: i32
    private role: SocketRole

    // Adopt a newly configured descriptor exactly once inside net.
    func Socket(self, fd: i32, initial_role: SocketRole) {
        self.descriptor = fd
        self.role = initial_role
    }

    // Ends use through every handle, even when the OS reports an error.
    pub func close(self) -> Status

    // True permits transfers. On false, watch for writes and try again.
    // A failed attempt closes the socket for every holder.
    pub func finish_connect(self) -> Result<bool>

    // Return the bound port in host byte order.
    pub func local_port(self) -> Result<u16>

    // On a listener, try once. Ok(null) means wait for readiness again.
    // A returned socket has a lifetime independent of the listener.
    pub func accept(self) -> Result<Socket?>

    // One nonblocking attempt on the nonempty suffix starting at offset.
    // Only receive writes bytes. The caller advances by the actual count.
    pub func receive(self, var bytes: [u8], offset: u64) -> Result<Transfer>
    pub func send(self, const bytes: [u8], offset: u64) -> Result<Transfer>

    // Borrow the open descriptor for one wait. Keep this socket alive and
    // open through dispatch. Watch for writes while connecting or sending.
    pub func watch(self, batch: WaitSet, writing: bool) -> Result<i32>

    final func finish(self) {
        // Only explicit close can report a failure to the caller.
        let _ = self.close()
    }
}

// Listen on an OS-assigned IPv4 loopback port, without blocking on accept.
pub func listen_local() -> Result<Socket>

// Start an IPv4 loopback connection. Confirm with finish_connect before I/O.
pub func connect_local(port: u16) -> Result<Socket>

// Retry leaves the offset unchanged. End means receive EOF, not write closure.
pub enum Transfer {
    Progress(count: u64)
    Retry
    End
}
