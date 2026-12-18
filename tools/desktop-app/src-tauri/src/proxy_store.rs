use super::{
    decode_proxy_credentials, encode_proxy_credentials, generate_proxy_credentials,
    keychain_proxy_credentials, ProxyCredentials,
};
use std::{
    env,
    ffi::OsStr,
    fs,
    io::{self, Write},
    path::Path,
};

pub(super) fn load(data: &Path) -> Result<ProxyCredentials, String> {
    select(
        data,
        env::var_os("COLLAVRE_DESKTOP_SECRET_STORE").as_deref(),
        keychain_proxy_credentials,
    )
}

fn select(
    data: &Path,
    mode: Option<&OsStr>,
    os: impl FnOnce() -> Result<ProxyCredentials, String>,
) -> Result<ProxyCredentials, String> {
    match mode {
        None => os(),
        Some(value) if value == "os" => os(),
        Some(value) if value == "file" => file_credentials(data)
            .map_err(|_| "Could not load or save desktop proxy credentials.".to_owned()),
        _ => Err("Invalid COLLAVRE_DESKTOP_SECRET_STORE (expected os or file).".to_owned()),
    }
}

fn file_credentials(data: &Path) -> io::Result<ProxyCredentials> {
    let dir = data.join("credentials");
    fs::create_dir_all(&dir)?;
    let path = dir.join("proxy.json");
    if !path.try_exists()? {
        let keys = generate_proxy_credentials().map_err(io::Error::other)?;
        let bytes = encode_proxy_credentials(&keys).map_err(io::Error::other)?;
        #[cfg(windows)]
        let mut tmp = tempfile::Builder::new().make_in(&dir, super::win::private_file)?;
        #[cfg(not(windows))]
        let mut tmp = tempfile::NamedTempFile::new_in(&dir)?;
        tmp.write_all(&bytes)?;
        tmp.as_file().sync_all()?;
        // Publish complete keys once. Concurrent launches reuse the winner's keys.
        match tmp.into_temp_path().persist_noclobber(&path) {
            Ok(_) => return Ok(keys),
            Err(e) if e.error.kind() == io::ErrorKind::AlreadyExists => (),
            Err(e) => return Err(e.error),
        }
    }
    let metadata = path.symlink_metadata()?;
    if !metadata.is_file() {
        return Err(io::ErrorKind::InvalidData.into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if metadata.permissions().mode() & 0o077 != 0 {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
    }
    decode_proxy_credentials(&fs::read(path)?).map_err(io::Error::other)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn load_file(data: &Path) -> Result<ProxyCredentials, String> {
        select(data, Some(OsStr::new("file")), || {
            panic!("unexpected OS access")
        })
    }

    #[test]
    fn defaults_to_os_without_fallback() {
        let data = tempfile::tempdir().unwrap();
        for mode in [None, Some(OsStr::new("os"))] {
            assert_eq!(
                select(data.path(), mode, || Err("denied".into()))
                    .err()
                    .as_deref(),
                Some("denied")
            );
        }
        assert!(select(data.path(), Some(OsStr::new("bad")), || panic!()).is_err());
        assert_eq!(fs::read_dir(data.path()).unwrap().count(), 0);
    }

    #[test]
    fn concurrent_launches_and_restarts_share_one_private_key_set() {
        let data = tempfile::tempdir().unwrap();
        let launches = std::thread::scope(|scope| {
            let handles: Vec<_> = (0..4)
                .map(|_| scope.spawn(|| load_file(data.path()).unwrap()))
                .collect();
            handles
                .into_iter()
                .map(|h| h.join().unwrap())
                .collect::<Vec<_>>()
        });
        assert_eq!(launches.iter().filter(|k| k.regenerated).count(), 1);
        let keys = load_file(data.path()).unwrap();
        assert!(!keys.regenerated);
        for other in launches {
            assert_eq!(other.admin_key, keys.admin_key);
            assert_eq!(other.completion_key, keys.completion_key);
            assert_eq!(other.identity_secret, keys.identity_secret);
        }
        let dir = data.path().join("credentials");
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                dir.join("proxy.json")
                    .metadata()
                    .unwrap()
                    .permissions()
                    .mode()
                    & 0o777,
                0o600
            );
        }
    }

    #[cfg(unix)]
    #[test]
    fn rejects_shared_files_and_symlinks() {
        use std::os::unix::fs::{symlink, PermissionsExt};
        let data = tempfile::tempdir().unwrap();
        load_file(data.path()).unwrap();
        let path = data.path().join("credentials/proxy.json");
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
        assert!(load_file(data.path()).is_err());
        let target = data.path().join("target");
        fs::rename(&path, &target).unwrap();
        fs::set_permissions(&target, fs::Permissions::from_mode(0o600)).unwrap();
        symlink(target, path).unwrap();
        assert!(load_file(data.path()).is_err());
    }

    #[cfg(windows)]
    #[test]
    fn file_acl_is_protected_and_limited_to_owner() {
        let data = tempfile::tempdir().unwrap();
        load_file(data.path()).unwrap();
        let result = std::process::Command::new("powershell.exe")
            .env("TEST_FILE", data.path().join("credentials/proxy.json"))
            .args(["-NoProfile", "-Command", r#"
                # Do not load PowerShell Core modules into Windows PowerShell.
                $env:PSModulePath = "$PSHOME\Modules"
                $acl = Get-Acl -LiteralPath $env:TEST_FILE -ErrorAction Stop
                if (!$acl.AreAccessRulesProtected -or $acl.Access.Count -ne 1) { exit 1 }
                if ($acl.Access[0].IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value -ne 'S-1-3-4') { exit 1 }
            "#]).status().unwrap();
        assert!(result.success());
    }

    #[test]
    fn invalid_store_is_never_replaced_or_disclosed() {
        let data = tempfile::tempdir().unwrap();
        let dir = data.path().join("credentials");
        fs::write(&dir, "blocked").unwrap();
        assert!(load_file(data.path()).is_err());
        fs::remove_file(&dir).unwrap();
        fs::create_dir(&dir).unwrap();
        let path = dir.join("proxy.json");
        load_file(data.path()).unwrap();
        fs::write(&path, "sensitive").unwrap();
        assert!(!load_file(data.path()).err().unwrap().contains("sensitive"));
        assert_eq!(fs::read_to_string(path).unwrap(), "sensitive");
    }
}
