use std::{
    ffi::OsStr,
    path::Path,
    process::{Command, Stdio},
};

// Use a fresh temporary profile for each probe. Foundation and Qt may
// resolve the home directory differently on macOS.
pub fn isolated_command(tool: &OsStr, home: &Path) -> Command {
    let tool = Path::new(tool);
    let executable = if tool.components().count() > 1 {
        std::path::absolute(tool).expect("resolve probe path")
    } else {
        tool.to_owned()
    };
    #[cfg(target_os = "macos")]
    let mut cmd = {
        let mut sandbox = Command::new("/usr/bin/sandbox-exec");
        sandbox
            .args(["-p", "(version 1)(allow default)(deny network*)"])
            .arg(executable);
        sandbox
    };
    #[cfg(not(target_os = "macos"))]
    let mut cmd = Command::new(executable);
    cmd.env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HOME", home)
        .env("CFFIXED_USER_HOME", home)
        .env("XDG_CONFIG_HOME", home.join(".config"))
        .env("TMPDIR", home)
        .current_dir(home)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd
}
