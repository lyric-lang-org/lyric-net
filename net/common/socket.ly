package net

// Counted handles share one socket, not copies of the OS descriptor.
pub value class Socket {
    private descriptor: i32

    // Adopt a newly configured descriptor exactly once inside net.
    func Socket(self, fd: i32) {
        self.descriptor = fd
    }

    // Ends use through every handle, even when the OS reports an error.
    pub func close(self) -> Status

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
    // open through dispatch. Watch for writes only while output is pending.
    pub func watch(self, batch: WaitSet, writing: bool) -> Result<i32>

    final func finish(self) {
        // Only explicit close can report a failure to the caller.
        let _ = self.close()
    }
}

// Listen on an OS-assigned IPv4 loopback port, without blocking on accept.
pub func listen_local() -> Result<Socket>

// Retry leaves the offset unchanged. End means receive EOF, not write closure.
pub enum Transfer {
    Progress(count: u64)
    Retry
    End
}
