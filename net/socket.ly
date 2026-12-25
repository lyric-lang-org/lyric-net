package net

import common

extern "C" func lyric_net_listen_local() -> i64
extern "C" func lyric_net_close(fd: i32) -> i32

pub ffi func listen_local() -> Result<Socket> {
    let fd = lyric_net_listen_local()
    if fd < 0 {
        let error_number = -fd - 1
        return Result<Socket>.Err(Status.error(StatusCode.Unavailable,
            f"Cannot open loopback listener (errno {error_number})"))
    }
    return Result<Socket>.Ok(Socket(fd as i32))
}

pub ffi func Socket.close(self) -> Status {
    let fd = self.descriptor
    if fd < 0 {
        return Status.ok()
    }
    // Never retry: another socket may already have this number.
    self.descriptor = -1
    if lyric_net_close(fd) != 0 {
        return Status.error(StatusCode.Unknown, "Socket close failed")
    }
    return Status.ok()
}

extern "C" func lyric_net_port(fd: i32) -> i64
extern "C" func lyric_net_accept(listener: i32) -> i64

pub ffi func Socket.local_port(self) -> Result<u16> {
    if self.descriptor < 0 {
        return Result<u16>.Err(Status.error(StatusCode.FailedPrecondition, "Socket is closed"))
    }
    let port = lyric_net_port(self.descriptor)
    if port < 0 {
        let error_number = -port - 1
        return Result<u16>.Err(Status.error(StatusCode.Unknown,
            f"Cannot get local port (errno {error_number})"))
    }
    return Result<u16>.Ok(port as u16)
}

pub ffi func Socket.accept(self) -> Result<Socket?> {
    if self.descriptor < 0 {
        return Result<Socket?>.Err(Status.error(StatusCode.FailedPrecondition, "Socket is closed"))
    }
    let fd = lyric_net_accept(self.descriptor)
    if fd == -1 {
        return Result<Socket?>.Ok(null)
    }
    if fd < 0 {
        let error_number = -fd - 1
        return Result<Socket?>.Err(Status.error(StatusCode.Unavailable,
            f"Cannot accept connection (errno {error_number})"))
    }
    return Result<Socket?>.Ok(Socket(fd as i32))
}

extern "C" func lyric_net_receive(fd: i32, bytes: ref [u8], offset: u64) -> i64
extern "C" func lyric_net_send(fd: i32, bytes: [u8], offset: u64) -> i64

func check_transfer(fd: i32, length: u64, offset: u64) -> Status {
    if fd < 0 {
        return Status.error(StatusCode.FailedPrecondition, "Socket is closed")
    }
    if offset >= length {
        return Status.error(StatusCode.InvalidArgument, "Transfer requires a nonempty buffer suffix")
    }
    return Status.ok()
}

// Native send converts a zero count to an error. Only receive can return zero.
func transfer_result(count: i64) -> Result<Transfer> {
    if count > 0 {
        return Result<Transfer>.Ok(Transfer.Progress(count as u64))
    }
    if count == 0 {
        return Result<Transfer>.Ok(Transfer.End)
    }
    if count == -1 {
        return Result<Transfer>.Ok(Transfer.Retry)
    }
    let error_number = -count - 1
    return Result<Transfer>.Err(Status.error(StatusCode.Unknown,
        f"Socket transfer failed (errno {error_number})"))
}

pub ffi func Socket.receive(self, var bytes: [u8], offset: u64) -> Result<Transfer> {
    let status = check_transfer(self.descriptor, len(bytes), offset)
    if !status.is_ok() {
        return Result<Transfer>.Err(status)
    }
    let count = lyric_net_receive(self.descriptor, ref bytes, offset)
    return transfer_result(count)
}

pub ffi func Socket.send(self, const bytes: [u8], offset: u64) -> Result<Transfer> {
    let status = check_transfer(self.descriptor, len(bytes), offset)
    if !status.is_ok() {
        return Result<Transfer>.Err(status)
    }
    let count = lyric_net_send(self.descriptor, bytes, offset)
    return transfer_result(count)
}
