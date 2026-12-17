use super::*;
use std::io;
use std::os::windows::{
    io::{AsRawHandle, FromRawHandle, OwnedHandle},
    process::CommandExt,
};
use std::ptr::{null, null_mut};
use windows_sys::Win32::{
    Foundation::{ERROR_INSUFFICIENT_BUFFER, ERROR_NOT_FOUND},
    NetworkManagement::IpHelper::*,
    Security::Credentials::*,
    System::{
        JobObjects::*,
        Threading::{GetCurrentProcess, CREATE_NO_WINDOW},
    },
};

pub(super) fn hide_console(command: &mut Command) {
    command.creation_flags(CREATE_NO_WINDOW);
}

pub(super) fn ruby_command(root: &Path) -> Command {
    let mut command = Command::new(root.join("tools/desktop-app/vendor/ruby/bin/ruby.exe"));
    hide_console(&mut command);
    for (name, _) in std::env::vars_os() {
        let upper = name.to_string_lossy().to_ascii_uppercase();
        if upper.starts_with("BUNDLE_")
            || matches!(
                upper.as_str(),
                "RUBYLIB" | "RUBYOPT" | "GEM_HOME" | "GEM_PATH"
            )
        {
            command.env_remove(name);
        }
    }
    command
}

// Children inherit job membership, including migration subprocesses. The last
// handle closes on normal exit and on crashes, without trusting a stored PID.
pub(super) fn desktop_job() -> io::Result<OwnedHandle> {
    unsafe {
        let raw = CreateJobObjectW(null(), null());
        if raw.is_null() {
            return Err(io::Error::last_os_error());
        }
        let job = OwnedHandle::from_raw_handle(raw);
        let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if SetInformationJobObject(
            job.as_raw_handle(),
            JobObjectExtendedLimitInformation,
            (&limits as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
            size_of_val(&limits) as u32,
        ) == 0
            || AssignProcessToJobObject(job.as_raw_handle(), GetCurrentProcess()) == 0
        {
            return Err(io::Error::last_os_error());
        }
        Ok(job)
    }
}

pub(super) fn keychain_proxy_credentials() -> Result<ProxyCredentials, String> {
    let mut target: Vec<u16> = PROXY_KEYCHAIN_SERVICE.encode_utf16().chain([0]).collect();
    let mut entry = null_mut();
    // CredReadW owns the returned blob until CredFree. Decode into owned strings.
    unsafe {
        if CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut entry) != 0 {
            let value = entry
                .as_ref()
                .ok_or_else(|| io::Error::from(io::ErrorKind::InvalidData).to_string())?;
            let bytes = if value.CredentialBlob.is_null() {
                &[]
            } else {
                std::slice::from_raw_parts(value.CredentialBlob, value.CredentialBlobSize as usize)
            };
            let result = decode_proxy_credentials(bytes);
            CredFree(entry.cast());
            return result;
        }
    }
    let error = io::Error::last_os_error();
    if error.raw_os_error() != Some(ERROR_NOT_FOUND as i32) {
        return Err(error.to_string());
    }
    let keys = generate_proxy_credentials()?;
    let mut bytes = encode_proxy_credentials(&keys)?;
    let credential = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: target.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        CredentialBlob: bytes.as_mut_ptr(),
        CredentialBlobSize: bytes.len() as u32,
        ..Default::default()
    };
    if unsafe { CredWriteW(&credential, 0) } == 0 {
        return Err(io::Error::last_os_error().to_string());
    }
    Ok(keys)
}

pub(super) fn proxy_child_owns_listener(child: &mut Child, port: u16) -> bool {
    matches!(child.try_wait(), Ok(None)) && owns_listener(child.id(), port)
}

fn owns_listener(pid: u32, port: u16) -> bool {
    // IPv4 owner table: one DWORD count followed by DWORD-aligned rows.
    const AF_INET: u32 = 2;
    let mut size = 0;
    unsafe {
        if GetExtendedTcpTable(
            null_mut(),
            &mut size,
            0,
            AF_INET,
            TCP_TABLE_OWNER_PID_LISTENER,
            0,
        ) != ERROR_INSUFFICIENT_BUFFER
        {
            return false;
        }
        let mut buffer = vec![0u32; (size as usize).div_ceil(4)];
        if GetExtendedTcpTable(
            buffer.as_mut_ptr().cast(),
            &mut size,
            0,
            AF_INET,
            TCP_TABLE_OWNER_PID_LISTENER,
            0,
        ) != 0
        {
            return false;
        }
        let count = buffer[0] as usize;
        if count > (buffer.len() - 1) * 4 / size_of::<MIB_TCPROW_OWNER_PID>() {
            return false;
        }
        let rows = std::slice::from_raw_parts(
            buffer.as_ptr().add(1).cast::<MIB_TCPROW_OWNER_PID>(),
            count,
        );
        rows.iter().any(|r| {
            r.dwOwningPid == pid
                && r.dwLocalAddr.to_ne_bytes() == [127, 0, 0, 1]
                && u16::from_be(r.dwLocalPort as u16) == port
        })
    }
}

#[test]
fn listener_must_belong_to_the_expected_process() {
    let socket = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = socket.local_addr().unwrap().port();
    assert!(owns_listener(std::process::id(), port));
    assert!(!owns_listener(0, port));
}

// Create the temporary file with a protected owner-only DACL before writing
// any keys. Moving it within the directory preserves this descriptor.
pub(super) fn private_file(path: &Path) -> io::Result<File> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::{
        Foundation::{LocalFree, GENERIC_WRITE, INVALID_HANDLE_VALUE},
        Security::{
            Authorization::{
                ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
            },
            SECURITY_ATTRIBUTES,
        },
        Storage::FileSystem::{CreateFileW, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_DELETE},
    };
    let name: Vec<u16> = path.as_os_str().encode_wide().chain([0]).collect();
    let mut descriptor = null_mut();
    unsafe {
        if ConvertStringSecurityDescriptorToSecurityDescriptorW(
            windows_sys::core::w!("D:P(A;;FA;;;OW)"),
            SDDL_REVISION_1,
            &mut descriptor,
            null_mut(),
        ) == 0
        {
            return Err(io::Error::last_os_error());
        }
        let attributes = SECURITY_ATTRIBUTES {
            nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: descriptor,
            bInheritHandle: 0,
        };
        let handle = CreateFileW(
            name.as_ptr(),
            GENERIC_WRITE,
            FILE_SHARE_DELETE,
            &attributes,
            CREATE_NEW,
            FILE_ATTRIBUTE_NORMAL,
            null_mut(),
        );
        let result = if handle == INVALID_HANDLE_VALUE {
            Err(io::Error::last_os_error())
        } else {
            Ok(File::from_raw_handle(handle))
        };
        LocalFree(descriptor);
        result
    }
}
