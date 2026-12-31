//! Opt in with scripts/test-disk-full.sh [--apfs]. No fault injection or vault secrets.
#![cfg(target_os = "macos")]

use std::{
    fs::{self, File},
    io::Write,
    os::unix::fs::MetadataExt,
    path::Path,
    process::Command,
};
use vault_store::{Error, Store};

const MIB: usize = 1024 * 1024;

fn isolated_fixture(apfs: bool, limit_mib: usize) -> tempfile::TempDir {
    let run = std::env::var("VAULTA_ENOSPC_RUN").expect("run scripts/test-disk-full.sh");
    assert!(run.len() == 10 && run.bytes().all(|b| b.is_ascii_alphanumeric()));
    let root = Path::new("/private/tmp").join(format!("vaulta-enospc.{run}"));
    let volume = root.join("volume");
    assert_eq!(volume.canonicalize().unwrap(), volume);
    let dir = root.metadata().unwrap();
    assert_eq!(dir.mode() & 0o777, 0o700);
    let image = root.join("test.sparseimage").symlink_metadata().unwrap();
    assert!(image.is_file() && image.uid() == dir.uid() && image.len() <= 144 * MIB as u64);
    let device = volume.metadata().unwrap().dev();
    assert_ne!(device, dir.dev());
    // Match this mount to the device returned by hdiutil, even after a slow build.
    let df = Command::new("/bin/df")
        .arg("-kP")
        .arg(&volume)
        .output()
        .unwrap();
    assert!(df.status.success());
    let output = String::from_utf8(df.stdout).unwrap();
    let fields: Vec<_> = output.lines().nth(1).unwrap().split_whitespace().collect();
    assert_eq!(fields[0], std::env::var("VAULTA_ENOSPC_DEVICE").unwrap());
    assert_eq!(Path::new(fields[5]), volume);
    assert!(
        (limit_mib / 2 * 1024..=limit_mib * 1024).contains(&fields[1].parse::<usize>().unwrap())
    );
    let mount = Command::new("/sbin/mount")
        .args(["-t", if apfs { "apfs" } else { "hfs" }])
        .output()
        .unwrap();
    assert!(mount.status.success());
    let prefix = format!("{} on {} (", fields[0], volume.display());
    assert!(
        String::from_utf8(mount.stdout)
            .unwrap()
            .lines()
            .any(|line| line.starts_with(&prefix))
    );
    let fixture = tempfile::tempdir_in(volume).unwrap();
    assert_eq!(fixture.path().metadata().unwrap().dev(), device);
    fixture
}

#[test]
#[ignore = "requires the disposable volume from scripts/test-disk-full.sh"]
fn real_enospc_preserves_original_and_allows_retry_and_restore() {
    let (apfs, limit_mib) = match std::env::var("VAULTA_ENOSPC_FS").unwrap().as_str() {
        "APFS" => (true, 128),
        "HFS+" => (false, 64),
        _ => panic!("Unexpected filesystem"),
    };
    let fixture = isolated_fixture(apfs, limit_mib);
    let path = fixture.path().join("fixture.kdbx");
    let original = vec![0x55; 2 * MIB];
    let next = vec![0xaa; 8 * MIB];
    let mut store = Store::create(&path, &original).unwrap();
    let inode = path.metadata().unwrap().ino();
    let check_original = || {
        assert_eq!(path.metadata().unwrap().ino(), inode);
        assert!(Store::open(&path).unwrap().1 == original);
    };

    let filler = fixture.path().join("filler");
    let fill = || {
        let mut file = File::create_new(&filler).unwrap();
        assert_eq!(
            file.metadata().unwrap().dev(),
            path.metadata().unwrap().dev()
        );
        // Positive-length writes consume blocks even on APFS. A sparse extension
        // or a cloned copy would not reliably exhaust the container.
        let block = vec![0x5a; MIB];
        let error = (0..limit_mib)
            .try_for_each(|_| file.write_all(&block))
            .expect_err("aborting at the write limit");
        assert_eq!(error.raw_os_error(), Some(libc::ENOSPC));
        file
    };
    let file = fill();
    assert_eq!(store.save(&next, |_| true), Err(Error::NoSpace));
    check_original();
    assert!(store.backups().unwrap().is_empty());

    // Allow the backup to finish, but leave too little space for the staged revision.
    file.set_len(file.metadata().unwrap().len() - 5 * MIB as u64)
        .unwrap();
    file.sync_all().unwrap();
    drop(file);
    assert_eq!(store.save(&next, |_| true), Err(Error::NoSpace));
    check_original();
    let snapshots = store.backups().unwrap();
    assert_eq!(snapshots.len(), 1);
    assert!(fs::read(&snapshots[0]).unwrap() == original);

    fs::remove_file(&filler).unwrap();
    store.save(&next, |bytes| bytes == next).unwrap();
    assert!(Store::open(&path).unwrap().1 == next);
    let saved_inode = path.metadata().unwrap().ino();
    drop(fill());
    assert_eq!(store.restore(&snapshots[0], |_| true), Err(Error::NoSpace));
    assert_eq!(path.metadata().unwrap().ino(), saved_inode);
    assert!(Store::open(&path).unwrap().1 == next);
    assert!(fs::read(&snapshots[0]).unwrap() == original);

    fs::remove_file(&filler).unwrap();
    store
        .restore(&snapshots[0], |bytes| bytes == original)
        .unwrap();
    assert!(Store::open(&path).unwrap().1 == original);
}
