use rustix::event::{PollFd, PollFlags, Timespec, poll};
use std::io::{self, Read};
use zeroize::Zeroizing;

// The CLI is single-threaded. Defer termination while the terminal is in
// no-echo mode, then let the OS deliver pending signals after restoration.
const INTERRUPTS: [libc::c_int; 5] = [
    libc::SIGINT,
    libc::SIGTERM,
    libc::SIGHUP,
    libc::SIGQUIT,
    libc::SIGTSTP,
];

struct SignalMask(libc::sigset_t);

impl SignalMask {
    fn block() -> io::Result<Self> {
        // SAFETY: sigset_t is plain storage. Each set is initialized by libc
        // before it is read, and the pointers live for the duration of the call.
        unsafe {
            let mut set = std::mem::zeroed();
            let mut original = std::mem::zeroed();
            libc::sigemptyset(&mut set);
            for sig in INTERRUPTS {
                if libc::sigaddset(&mut set, sig) != 0 {
                    return Err(io::Error::last_os_error());
                }
            }
            let rc = libc::pthread_sigmask(libc::SIG_BLOCK, &set, &mut original);
            if rc != 0 {
                return Err(io::Error::from_raw_os_error(rc));
            }
            Ok(Self(original))
        }
    }

    fn interrupted() -> io::Result<bool> {
        // SAFETY: only inspect the output set after successful initialization.
        unsafe {
            let mut pending = std::mem::zeroed();
            if libc::sigpending(&mut pending) != 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(INTERRUPTS
                .iter()
                .any(|&s| libc::sigismember(&pending, s) != 0))
        }
    }
}

impl Drop for SignalMask {
    fn drop(&mut self) {
        // SAFETY: this is the calling thread's saved signal mask.
        unsafe { libc::pthread_sigmask(libc::SIG_SETMASK, &self.0, std::ptr::null_mut()) };
    }
}

// Keep terminal editing in rpassword, but disable echo *before* publishing
// the prompt. Treat interruption and EOF even after partial input as aborts.
struct PromptInput(std::fs::File);

impl Read for PromptInput {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let timeout = Timespec {
            tv_sec: 0,
            tv_nsec: 100_000_000,
        };
        let n = loop {
            if SignalMask::interrupted()? {
                return Err(io::Error::other("password entry cancelled"));
            }
            match self.0.read(buf) {
                Err(err) if err.kind() == io::ErrorKind::WouldBlock => {
                    // Readiness can disappear before the next read. Keep the
                    // read nonblocking so a pending signal can cancel it.
                    let mut fds = [PollFd::new(&self.0, PollFlags::IN)];
                    poll(&mut fds, Some(&timeout))?;
                }
                result => break result?,
            }
        };
        if n == 0 || buf[..n].iter().any(|b| matches!(b, 3 | 4)) || SignalMask::interrupted()? {
            return Err(io::Error::other("password entry cancelled"));
        }
        Ok(n)
    }
}

pub fn read() -> io::Result<Zeroizing<String>> {
    use rustix::termios::{LocalModes, OptionalActions, SpecialCodeIndex, tcgetattr, tcsetattr};
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;

    let mut tty = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open("/dev/tty")?;
    // Keep nonblocking mode local to the input descriptor.
    let input = std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open("/dev/tty")?;
    let config = rpassword::ConfigBuilder::new()
        .input_reader(PromptInput(input))
        .output_discard()
        .build();
    let original = tcgetattr(&tty)?;
    let mut hidden = original.clone();
    hidden
        .local_modes
        .remove(LocalModes::ECHO | LocalModes::ECHONL | LocalModes::ICANON | LocalModes::ISIG);
    hidden.special_codes[SpecialCodeIndex::VMIN] = 1;
    hidden.special_codes[SpecialCodeIndex::VTIME] = 0;
    let _signals = SignalMask::block()?;
    tcsetattr(&tty, OptionalActions::Flush, &hidden)?;
    let result = tty
        .write_all(b"Master password: ")
        .and_then(|_| rpassword::read_password_with_config(config))
        .map(Zeroizing::new);
    rustix::io::retry_on_intr(|| tcsetattr(&tty, OptionalActions::Flush, &original))?;
    tty.write_all(b"\n")?;
    result
}
