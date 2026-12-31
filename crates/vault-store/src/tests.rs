use super::*;
use std::os::unix::fs::{PermissionsExt, symlink};
use tempfile::TempDir;

fn fixture() -> (TempDir, PathBuf, Store) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("example.kdbx");
    let store = Store::create(&path, b"original").unwrap();
    (dir, path, store)
}

fn valid(_: &[u8]) -> bool {
    true
}

#[test]
fn creation_is_private_and_never_clobbers() {
    let (_dir, path, store) = fixture();
    assert!(matches!(
        Store::create(&path, b"bad"),
        Err(Error::AlreadyExists)
    ));
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(Store::open(&path).unwrap().1, b"original");
    assert!(store.backups().unwrap().is_empty());
}

#[test]
fn versioned_backups_survive_failure_retry_and_restore() {
    let (_dir, path, mut store) = fixture();
    store.save(b"second", |bytes| bytes == b"second").unwrap();
    for _ in 0..2 {
        assert_eq!(store.save(b"corrupt", |_| false), Err(Error::Verification));
        assert_eq!(fs::read(&path).unwrap(), b"second");
    }
    let backups = store.backups().unwrap();
    assert_eq!(backups.len(), 2);
    assert_eq!(fs::read(&backups[0]).unwrap(), b"second");
    assert_eq!(fs::read(&backups[1]).unwrap(), b"original");
    assert_eq!(
        store.restore(&backups[1], |_| false),
        Err(Error::Verification)
    );
    assert_eq!(fs::read(&path).unwrap(), b"second");
    store
        .restore(&backups[1], |bytes| bytes == b"original")
        .unwrap();
    assert_eq!(Store::open(&path).unwrap().1, b"original");
    store.save(b"third", valid).unwrap();
}

#[test]
fn retention_is_scoped_to_one_vault_and_ignores_unmanaged_files() {
    let (dir, path, mut store) = fixture();
    let mut other = Store::create(&dir.path().join("other.kdbx"), b"separate").unwrap();
    other.save(b"another", valid).unwrap();
    store.save(&[0], valid).unwrap();
    let first = store.backups().unwrap().remove(0);
    let unrelated = first.with_file_name("private.kdbx");
    fs::write(&unrelated, b"unmanaged").unwrap();
    assert_eq!(store.restore(&unrelated, valid), Err(Error::InvalidPath));
    for version in 1..=12 {
        Store::open(&path)
            .unwrap()
            .0
            .save(&[version], valid)
            .unwrap();
    }
    let backups = store.backups().unwrap();
    assert_eq!(backups.len(), 10);
    assert_eq!(fs::read(&backups[0]).unwrap(), [11]);
    assert_eq!(fs::read(&backups[9]).unwrap(), [2]);
    assert!(!first.exists());
    assert_eq!(fs::read(unrelated).unwrap(), b"unmanaged");
    assert_eq!(fs::read(&other.backups().unwrap()[0]).unwrap(), b"separate");
}

#[test]
fn standalone_export_does_not_need_original_directory() {
    let clean = tempfile::tempdir().unwrap();
    let destination = clean.path().join("export.kdbx");
    {
        let (_dir, _path, mut store) = fixture();
        store.save(b"latest", valid).unwrap();
        store.export(&destination).unwrap();
        assert_eq!(store.export(&destination), Err(Error::AlreadyExists));
    }
    let (mut recovered, bytes) = Store::open(&destination).unwrap();
    assert_eq!(bytes, b"latest");
    assert!(recovered.backups().unwrap().is_empty());
    recovered.save(b"recovered", valid).unwrap();
}

#[test]
fn stale_writers_and_external_changes_during_verification_cannot_commit() {
    let (_dir, path, mut store) = fixture();
    let (mut stale, _) = Store::open(&path).unwrap();
    store.save(b"second", valid).unwrap();
    assert_eq!(stale.save(b"bad", valid), Err(Error::Conflict));
    let result = store.save(b"third", |_| {
        fs::write(&path, b"edited").unwrap();
        true
    });
    assert_eq!(result, Err(Error::Conflict));
    assert_eq!(fs::read(&path).unwrap(), b"edited");
    assert_eq!(
        store.restore(&store.backups().unwrap()[0], valid),
        Err(Error::Conflict)
    );
}

#[test]
fn symlinks_and_readonly_targets_fail_closed() {
    let (dir, path, mut store) = fixture();
    let link = dir.path().join("link");
    symlink(&path, &link).unwrap();
    assert!(Store::open(&link).is_err());
    let external = dir.path().join("external");
    fs::create_dir(&external).unwrap();
    symlink(&external, dir.path().join(".example.kdbx.vaulta-backups")).unwrap();
    assert!(store.save(b"bad", valid).is_err());
    assert_eq!(fs::read_dir(external).unwrap().count(), 0);
    fs::set_permissions(&path, fs::Permissions::from_mode(0o400)).unwrap();
    assert_eq!(store.save(b"bad", valid), Err(Error::ReadOnly));
    assert_eq!(fs::read(path).unwrap(), b"original");
}

#[test]
fn interrupted_and_full_disk_writes_preserve_original_and_allow_retry() {
    for error in [Error::Interrupted, Error::NoSpace] {
        for point in [
            Point::BackupWrite,
            Point::StageWrite,
            Point::StageSync,
            Point::Replace,
            Point::ExportWrite,
        ] {
            let (dir, path, mut store) = fixture();
            let export = dir.path().join("export.kdbx");
            FAILURE.set(Some((point, error)));
            let result = if point == Point::ExportWrite {
                store.export(&export)
            } else {
                store.save(b"next", valid)
            };
            assert_eq!(result, Err(error), "{point:?}");
            assert_eq!(fs::read(&path).unwrap(), b"original");
            assert!(!export.exists());
            assert!(
                fs::read_dir(dir.path())
                    .unwrap()
                    .flatten()
                    .all(|entry| entry.path() == path || entry.path().is_dir())
            );
            store.save(b"retry", valid).unwrap();
            assert_eq!(fs::read(&store.backups().unwrap()[0]).unwrap(), b"original");
        }
    }
}

#[test]
fn post_commit_sync_failure_is_distinct_and_keeps_recovery_copy() {
    let (_dir, path, mut store) = fixture();
    FAILURE.set(Some((Point::CommitSync, Error::NoSpace)));
    assert_eq!(store.save(b"next", valid), Err(Error::Durability));
    assert_eq!(fs::read(path).unwrap(), b"next");
    assert_eq!(fs::read(&store.backups().unwrap()[0]).unwrap(), b"original");
}

#[test]
fn backup_directory_sync_is_retried_before_replacing_the_live_vault() {
    assert_backup_sync_retried(Point::BackupDirectorySync);
}

#[test]
fn backup_snapshot_sync_is_retried_before_replacing_the_live_vault() {
    assert_backup_sync_retried(Point::BackupSync);
}

fn assert_backup_sync_retried(point: Point) {
    let (_dir, path, mut store) = fixture();
    for _ in 0..2 {
        FAILURE.set(Some((point, Error::Io)));
        assert_eq!(store.save(b"next", valid), Err(Error::Io), "{point:?}");
        assert_eq!(fs::read(&path).unwrap(), b"original");
    }
    store.save(b"next", valid).unwrap();
    let snapshots = store.backups().unwrap();
    assert_eq!(snapshots.len(), 1);
    assert_eq!(fs::read(&snapshots[0]).unwrap(), b"original");
    assert_eq!(fs::read(&path).unwrap(), b"next");
}

#[test]
fn managed_snapshot_cannot_be_saved_in_place() {
    let (_dir, _path, mut store) = fixture();
    store.save(b"next", valid).unwrap();
    let path = store.backups().unwrap().remove(0);
    let (mut backup, _) = Store::open(&path).unwrap();
    assert!(backup.is_managed_snapshot());
    assert_eq!(backup.save(b"edit", valid), Err(Error::ReadOnly));
    assert_eq!(fs::read(&path).unwrap(), b"original");
}

#[test]
fn vault_made_read_only_during_verification_is_not_replaced() {
    let (_dir, path, mut store) = fixture();
    let result = store.save(b"next", |_| {
        fs::set_permissions(&path, fs::Permissions::from_mode(0o400)).unwrap();
        true
    });
    assert_eq!(result, Err(Error::ReadOnly));
    assert_eq!(fs::read(&path).unwrap(), b"original");
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o400
    );
}

#[test]
fn failed_restore_of_oldest_snapshot_does_not_delete_it() {
    let (_dir, path, mut store) = fixture();
    for i in 1..=10 {
        store.save(&[i], valid).unwrap();
    }
    let selected = store.backups().unwrap().pop().unwrap();
    FAILURE.set(Some((Point::Replace, Error::NoSpace)));
    assert_eq!(store.restore(&selected, valid), Err(Error::NoSpace));
    assert_eq!(fs::read(&path).unwrap(), [10]);
    assert_eq!(fs::read(&selected).unwrap(), b"original");
    store.restore(&selected, valid).unwrap();
    assert_eq!(fs::read(path).unwrap(), b"original");
    assert_eq!(store.backups().unwrap().len(), 10);
}

#[test]
fn temporary_file_changed_during_verification_is_not_published() {
    let (dir, path, mut store) = fixture();
    let result = store.save(b"next", |_| {
        for entry in fs::read_dir(dir.path()).unwrap().flatten() {
            if entry.path() != path && entry.path().is_file() {
                fs::write(entry.path(), b"changed").unwrap();
            }
        }
        true
    });
    assert_eq!(result, Err(Error::Verification));
    assert_eq!(fs::read(path).unwrap(), b"original");
}

#[test]
fn inherited_descriptor_does_not_block_next_save() {
    let (_dir, path, mut store) = fixture();
    for acquire in [AdvisoryLock::exclusive, AdvisoryLock::shared] {
        let file = regular(&path, true).unwrap();
        // Model a descriptor inherited between fork and exec on another thread.
        let inherited = file.try_clone().unwrap();
        let guard = acquire(file).unwrap();
        assert_eq!(store.save(b"blocked", valid), Err(Error::Conflict));
        drop(guard);
        store.save(b"next", valid).unwrap();
        drop(inherited);
    }
}

#[test]
fn concurrent_writers_cannot_both_commit() {
    let (_dir, path, mut first) = fixture();
    let (mut second, _) = Store::open(&path).unwrap();
    let (entered, waiting) = std::sync::mpsc::channel();
    let (resume, paused) = std::sync::mpsc::channel();
    let worker = std::thread::spawn(move || {
        first.save(b"first", |_| {
            entered.send(()).unwrap();
            paused
                .recv_timeout(std::time::Duration::from_secs(2))
                .is_ok()
        })
    });
    waiting.recv().unwrap();
    let result = second.save(b"second", valid);
    let _ = resume.send(());
    assert_eq!(worker.join().unwrap(), Ok(()));
    assert_eq!(result, Err(Error::Conflict));
    assert_eq!(fs::read(path).unwrap(), b"first");
}

#[test]
fn oversized_sparse_file_is_rejected_before_authentication() {
    let (_dir, path, _) = fixture();
    File::options()
        .write(true)
        .open(&path)
        .unwrap()
        .set_len(256 * 1024 * 1024 + 1)
        .unwrap();
    assert!(matches!(Store::open(&path), Err(Error::Verification)));
}

#[test]
fn lost_backup_during_verification_blocks_publication() {
    let (_dir, path, mut store) = fixture();
    let (observer, _) = Store::open(&path).unwrap();
    let result = store.save(b"next", |_| {
        fs::remove_file(&observer.backups().unwrap()[0]).unwrap();
        true
    });
    assert_eq!(result, Err(Error::Conflict));
    assert_eq!(fs::read(path).unwrap(), b"original");
}

#[test]
fn abrupt_process_exit_leaves_recoverable_data() {
    const CHILD: &str = "VAULT_STORE_CRASH_TEST";
    let points = [
        Point::BackupWrite,
        Point::StageWrite,
        Point::Replace,
        Point::CommitSync,
        Point::ExportWrite,
        Point::DirectWrite,
    ];
    if let Ok(index) = std::env::var(CHILD) {
        let point = points[index.parse::<usize>().unwrap()];
        // Create our own new fixture in the parent-supplied empty test directory.
        let mut store = Store::create(Path::new("crash-test.kdbx"), b"original").unwrap();
        CRASH.set(Some(point));
        if point == Point::ExportWrite {
            store.export(Path::new("export.kdbx")).unwrap();
        } else if point == Point::DirectWrite {
            let mut direct = File::create_new("direct.kdbx").unwrap();
            write_synced(&mut direct, b"original", point).unwrap();
        } else {
            store.save(b"changed", valid).unwrap();
        }
        panic!("crash point not reached");
    }

    for (index, point) in points.into_iter().enumerate() {
        let dir = tempfile::tempdir().unwrap();
        let mut child = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "tests::abrupt_process_exit_leaves_recoverable_data",
            ])
            .current_dir(dir.path())
            .env(CHILD, index.to_string())
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(10);
        while !dir.path().join("ready").is_file() {
            assert!(
                child.try_wait().unwrap().is_none(),
                "premature exit at {point:?}"
            );
            if std::time::Instant::now() > deadline {
                let _ = child.kill();
                let _ = child.wait();
                panic!("timeout at {point:?}");
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        child.kill().unwrap();
        assert!(!child.wait().unwrap().success());
        if point == Point::ExportWrite {
            assert!(!dir.path().join("export.kdbx").exists());
        } else if point == Point::DirectWrite {
            // Negative control. A direct write leaves a named partial file.
            assert_eq!(fs::read(dir.path().join("direct.kdbx")).unwrap(), b"orig");
        }
        let (mut store, data) = Store::open(&dir.path().join("crash-test.kdbx")).unwrap();
        if point == Point::CommitSync {
            assert_eq!(data, b"changed");
            assert_eq!(fs::read(&store.backups().unwrap()[0]).unwrap(), b"original");
        } else {
            assert_eq!(data, b"original");
        }
        store.save(b"retried", valid).unwrap();
    }
}

#[test]
fn direct_write_negative_control_exposes_partial_output_on_enospc() {
    let (dir, path, _store) = fixture();
    let mut file = File::create_new(dir.path().join("direct.kdbx")).unwrap();
    let error = Error::from(std::io::Error::from_raw_os_error(libc::ENOSPC));
    assert_eq!(error, Error::NoSpace);
    FAILURE.set(Some((Point::DirectWrite, error)));
    assert_eq!(
        write_synced(&mut file, b"original", Point::DirectWrite),
        Err(Error::NoSpace)
    );
    assert_eq!(fs::read(dir.path().join("direct.kdbx")).unwrap(), b"orig");
    assert_eq!(fs::read(path).unwrap(), b"original");
}

#[test]
fn cancellation_at_publication_preserves_the_original() {
    let (dir, path, mut store) = fixture();
    let destination = dir.path().join("copy.kdbx");
    let revoked = || None::<()>;
    assert_eq!(
        store.save_guarded(b"cancelled", valid, revoked),
        Err(Error::Interrupted)
    );
    assert_eq!(fs::read(&path).unwrap(), b"original");
    store.save(b"second", valid).unwrap();
    let backup = store.backups().unwrap().remove(0);
    assert_eq!(
        store.restore_guarded(&backup, valid, revoked),
        Err(Error::Interrupted)
    );
    assert_eq!(fs::read(&path).unwrap(), b"second");
    assert_eq!(
        store.export_guarded(&destination, revoked),
        Err(Error::Interrupted)
    );
    assert!(!destination.exists());
    assert!(matches!(
        Store::create_guarded(&destination, b"first", revoked),
        Err(Error::Interrupted)
    ));
    assert!(!destination.exists());
}

#[test]
fn derived_copy_requires_current_source_new_destination_and_active_session() {
    let (dir, path, store) = fixture();
    let dest = dir.path().join("copy.kdbx");
    let copy = || store.copy_guarded(&dest, b"copy", || Some(()));
    for point in [Point::StageWrite, Point::StageSync] {
        FAILURE.set(Some((point, Error::NoSpace)));
        assert_eq!(copy(), Err(Error::NoSpace));
        assert!(!dest.exists());
    }
    assert_eq!(
        store.copy_guarded(&dest, b"copy", || None::<()>),
        Err(Error::Interrupted)
    );
    assert!(!dest.exists());
    let writer = AdvisoryLock::exclusive(regular(&path, true).unwrap()).unwrap();
    assert_eq!(copy(), Err(Error::Conflict));
    drop(writer);
    assert_eq!(
        store.copy_guarded(&path, b"copy", || Some(())),
        Err(Error::AlreadyExists)
    );
    symlink(&path, &dest).unwrap();
    assert_eq!(copy(), Err(Error::AlreadyExists));
    assert!(dest.is_symlink());
    fs::remove_file(&dest).unwrap();
    // Another writer claims the destination after staging but before publish.
    let result = store.copy_guarded(&dest, b"copy", || {
        fs::write(&dest, b"other").unwrap();
        Some(())
    });
    assert_eq!(result, Err(Error::AlreadyExists));
    assert_eq!(fs::read(&dest).unwrap(), b"other");
    fs::remove_file(&dest).unwrap();
    copy().unwrap();
    assert_eq!(fs::read(&dest).unwrap(), b"copy");
    assert_eq!(fs::read(&path).unwrap(), b"original");
    fs::remove_file(&dest).unwrap();
    fs::write(&path, b"external").unwrap();
    assert_eq!(copy(), Err(Error::Conflict));
    fs::remove_file(&path).unwrap();
    assert_eq!(copy(), Err(Error::Conflict));
    assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 0);
}

#[test]
fn derived_copy_never_adopts_or_becomes_another_vaults_backup() {
    let (dir, path, source) = fixture();
    let destination = dir.path().join("other.kdbx");
    let mut prior = Store::create(&destination, b"prior").unwrap();
    prior.save(b"newer", valid).unwrap();
    let snapshot = prior.backups().unwrap().remove(0);
    fs::remove_file(&destination).unwrap();
    let copy = |p: &Path| source.copy_guarded(p, b"independent", || Some(()));
    assert_eq!(copy(&destination), Err(Error::AlreadyExists));
    assert!(!destination.exists());
    let reserved = snapshot.with_file_name("snapshot-00000000000000000002.kdbx");
    assert_eq!(copy(&reserved), Err(Error::InvalidPath));
    assert!(!reserved.exists());
    assert_eq!(fs::read(snapshot).unwrap(), b"prior");
    assert_eq!(fs::read(path).unwrap(), b"original");
}

#[test]
fn publishing_a_vault_preserves_backup_ownership() {
    let (dir, source_path, source) = fixture();
    let destination = dir.path().join("other.kdbx");
    let mut prior = Store::create(&destination, b"prior").unwrap();
    prior.save(b"newer", valid).unwrap();
    let snapshot = prior.backups().unwrap().remove(0);
    fs::remove_file(&destination).unwrap();

    assert!(matches!(
        Store::create(&destination, b"unrelated"),
        Err(Error::AlreadyExists)
    ));
    assert_eq!(source.export(&destination), Err(Error::AlreadyExists));
    assert!(!destination.exists());
    assert_eq!(fs::read(snapshot).unwrap(), b"prior");
    assert_eq!(fs::read(source_path).unwrap(), b"original");
}

#[test]
fn publishing_a_vault_cannot_create_a_managed_snapshot() {
    let (dir, source_path, mut source) = fixture();
    source.save(b"newer", valid).unwrap();
    let snapshot = source.backups().unwrap().remove(0);
    let backups = snapshot.parent().unwrap();
    let alias = dir.path().join("alias");
    symlink(backups, &alias).unwrap();
    for parent in [backups, alias.as_path()] {
        let reserved = parent.join("snapshot-00000000000000000002.kdbx");
        assert!(matches!(
            Store::create(&reserved, b"unrelated"),
            Err(Error::InvalidPath)
        ));
        assert_eq!(source.export(&reserved), Err(Error::InvalidPath));
        assert_eq!(
            source.copy_guarded(&reserved, b"unrelated", || Some(())),
            Err(Error::InvalidPath)
        );
        assert!(!reserved.exists());
    }
    assert_eq!(fs::read(snapshot).unwrap(), b"original");
    assert_eq!(fs::read(source_path).unwrap(), b"newer");
}

#[test]
fn publishing_a_vault_reserves_snapshot_name_case_variants() {
    let (dir, _, mut source) = fixture();
    source.save(b"newer", valid).unwrap();
    let snapshot = source.backups().unwrap().remove(0);
    let mixed_case_dir = dir.path().join(".other.kdbx.Vaulta-Backups");
    fs::create_dir(&mixed_case_dir).unwrap();
    for path in [
        snapshot.with_file_name("Snapshot-00000000000000000002.KDBX"),
        mixed_case_dir.join("snapshot-00000000000000000002.kdbx"),
    ] {
        assert!(matches!(
            Store::create(&path, b"unrelated"),
            Err(Error::InvalidPath)
        ));
        assert_eq!(source.export(&path), Err(Error::InvalidPath));
        assert_eq!(
            source.copy_guarded(&path, b"unrelated", || Some(())),
            Err(Error::InvalidPath)
        );
        assert!(!path.exists());
    }
    source.save(b"latest", valid).unwrap();
    assert_eq!(source.backups().unwrap().len(), 2);
}

#[test]
fn publishing_a_vault_checks_backup_ownership_at_commit() {
    let (dir, _, source) = fixture();
    let destination = dir.path().join("other.kdbx");
    assert_eq!(
        source.export_guarded(&destination, || {
            fs::create_dir(backup_dir(&destination)).unwrap();
            Some(())
        }),
        Err(Error::AlreadyExists)
    );
    assert!(!destination.exists());
}

#[test]
fn publishing_a_vault_accepts_long_filenames_without_a_possible_backup() {
    let (dir, _, source) = fixture();
    let destination = dir.path().join(format!("{}.kdbx", "a".repeat(240)));
    source.export(&destination).unwrap();
    assert_eq!(fs::read(&destination).unwrap(), b"original");
}
