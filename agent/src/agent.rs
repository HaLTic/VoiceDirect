use crate::{relay, wire};
use std::{fs, io, process::Stdio, sync::OnceLock, time::Duration};
use tokio::{
    io::AsyncReadExt,
    net::UnixListener,
    process::Command,
    signal::unix::{signal, SignalKind},
    sync::watch,
    task::JoinSet,
    time::{sleep, timeout},
};

const APP: &str = "/Applications/Mitmproxy Redirector.app/Contents/MacOS/Mitmproxy Redirector";
static UPDATES: OnceLock<watch::Sender<Vec<u32>>> = OnceLock::new();

extern "C" {
    fn observe_discord(callback: extern "C" fn(*const u32, usize));
    fn getuid() -> u32;
}

// The observer calls this synchronously while the PID buffer is alive.
extern "C" fn publish(raw: *const u32, len: usize) {
    let mut ids = if len == 0 || raw.is_null() {
        vec![]
    } else {
        unsafe { std::slice::from_raw_parts(raw, len) }.to_vec()
    };
    ids.sort_unstable();
    ids.dedup();
    UPDATES.get().unwrap().send_if_modified(|old| {
        if *old == ids {
            false
        } else {
            *old = ids;
            true
        }
    });
}

fn report(message: &str) {
    // WorkingDirectory is the user's private app support directory.
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    if fs::write("status.tmp", format!("{stamp} {message}\n")).is_ok() {
        let _ = fs::rename("status.tmp", "status");
    }
}

fn disconnected() -> io::Error {
    io::Error::from(io::ErrorKind::ConnectionAborted)
}

async fn session(ids: &mut watch::Receiver<Vec<u32>>) -> io::Result<()> {
    let dir = tempfile::Builder::new().prefix("vd-").tempdir_in("/tmp")?;
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700))?;
    let path = dir.path().join("relay.sock");
    let listener = UnixListener::bind(&path)?;
    let me = unsafe { getuid() };
    report("Starting Mitmproxy Redirector. Check macOS network extension approval.");
    let mut child = Command::new(APP)
        .arg(&path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()?;
    let awaiting = timeout(Duration::from_secs(90), listener.accept());
    tokio::pin!(awaiting);
    let (mut control, _) = loop {
        tokio::select! {
            result = &mut awaiting => break result??,
            update = ids.changed() => {
                update.map_err(|_| disconnected())?;
                if ids.borrow().is_empty() { return Ok(()); }
            }
        }
    };
    let uid = control.peer_cred()?.uid();
    if uid != 0 && uid != me {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    let mut selected = ids.borrow_and_update().clone();
    if selected.is_empty() {
        return Ok(());
    }
    wire::write(&mut control, &wire::Filter::only(&selected)?).await?;
    report("Ready. Join a new Discord voice channel.");
    let mut check = [0u8; 1];
    let mut flows: JoinSet<io::Result<()>> = JoinSet::new();
    let mut child_exited = false;
    loop {
        tokio::select! {
            updated = ids.changed() => {
                updated.map_err(|_| disconnected())?;
                selected = ids.borrow_and_update().clone();
                if selected.is_empty() { break; }
                wire::write(&mut control, &wire::Filter::only(&selected)?).await?;
            }
            _ = control.read(&mut check) => return Err(disconnected()),
            _ = child.wait(), if !child_exited => { child_exited = true; }
            accepted = listener.accept() => {
                let (stream, _) = accepted?;
                if stream.peer_cred()?.uid() != uid || flows.len() >= 512 { continue; }
                let permitted = selected.clone();
                flows.spawn_local(async move {
                    relay::forward(stream, permitted, report).await
                });
            }
            Some(completed) = flows.join_next(), if !flows.is_empty() => {
                if let Ok(Err(e)) = completed {
                    if matches!(e.kind(), io::ErrorKind::InvalidData | io::ErrorKind::PermissionDenied) {
                        report("A flow failed validation. Check the redirector version and Discord processes.");
                    }
                }
            }
        }
    }
    drop(control);
    drop(flows);
    if !child_exited {
        let _ = timeout(Duration::from_secs(2), child.wait()).await;
    }
    Ok(())
}

async fn supervise(mut ids: watch::Receiver<Vec<u32>>) {
    loop {
        if ids.borrow().is_empty() {
            report("Idle. Waiting for Discord.");
            if ids.changed().await.is_err() {
                return;
            }
            continue;
        }
        if let Err(e) = session(&mut ids).await {
            if e.kind() == io::ErrorKind::NotFound {
                report("Mitmproxy Redirector is missing. Reinstall the helper.");
            } else {
                report("Extension unavailable. Check approval or close other capture tools. Retrying in 30 seconds.");
            }
            tokio::select! { _ = sleep(Duration::from_secs(30)) => {}, _ = ids.changed() => {} }
        }
    }
}

pub fn run() {
    if unsafe { getuid() } == 0 || std::env::args().nth(1).as_deref() != Some("--agent") {
        eprintln!("Use Install.command in a normal macOS login session.");
        std::process::exit(1);
    }
    let (tx, rx) = watch::channel(Vec::new());
    UPDATES.set(tx).unwrap();
    // A failed worker must not leave a healthy-looking but inactive observer.
    std::panic::set_hook(Box::new(|_| {
        report("Worker failed. Check the installed version.");
        std::process::exit(1);
    }));
    std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let tasks = tokio::task::LocalSet::new();
        tasks.block_on(&rt, async {
            let mut term = signal(SignalKind::terminate()).unwrap();
            let mut interrupt = signal(SignalKind::interrupt()).unwrap();
            tokio::select! {
                _ = supervise(rx) => {},
                _ = term.recv() => {},
                _ = interrupt.recv() => {},
            }
        });
        drop(tasks);
        drop(rt);
        report("Stopped.");
        std::process::exit(0);
    });
    unsafe {
        observe_discord(publish);
    }
}
