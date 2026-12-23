use macrohard_todo_ut::{api::Api, logging, mock_webdav::MockWebDav, storage::Storage};
use rand::{rngs::OsRng, RngCore};
use serde_json::json;
use std::{
    env, fs,
    io::Write,
    path::{Path, PathBuf},
    process::{Command, ExitCode},
    sync::atomic::{AtomicBool, Ordering},
    thread,
    time::Duration,
};
use url::Url;

mod server;

#[derive(Default)]
struct Options {
    data_dir: Option<PathBuf>,
    bridge_file: Option<PathBuf>,
    no_ui: bool,
    mock_webdav: bool,
    seed_demo: bool,
    smoke_test: bool,
}

impl Options {
    fn parse() -> Result<Self, String> {
        let mut opts = Options::default();
        let mut args = env::args_os().skip(1);
        while let Some(arg) = args.next() {
            match arg.to_str() {
                Some("--data-dir" | "--bridge-file") => {
                    let path = args
                        .next()
                        .filter(|v| !v.is_empty() && !v.to_string_lossy().starts_with("--"))
                        .ok_or("MISSING_PATH")?;
                    if arg == "--data-dir" {
                        opts.data_dir = Some(path.into());
                    } else {
                        opts.bridge_file = Some(path.into());
                    }
                }
                Some("--no-ui") => opts.no_ui = true,
                Some("--mock-webdav") => opts.mock_webdav = true,
                Some("--seed-demo") => opts.seed_demo = true,
                Some("--smoke-test") => opts.smoke_test = true,
                _ => return Err("UNKNOWN_ARGUMENT".into()),
            }
        }
        Ok(opts)
    }

    fn root(&self) -> Result<PathBuf, String> {
        let mut root = if let Some(dir) = &self.data_dir {
            dir.clone()
        } else {
            env::var_os("XDG_DATA_HOME")
                .map(PathBuf::from)
                .filter(|p| p.is_absolute())
                .or_else(|| {
                    env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/share"))
                })
                .ok_or("NO_DATA_DIRECTORY")?
                .join("com.macrohardtodo.ut")
        };
        // Never load, replace or sync a user's real account during a mock run.
        if self.mock_webdav {
            root.push("mock-webdav");
        }
        Ok(root)
    }
}

struct BridgeFile(PathBuf);

impl BridgeFile {
    fn create(path: PathBuf, base: &str, token: &str) -> Result<Self, String> {
        let path = std::path::absolute(path).map_err(|_| "BRIDGE_PATH")?;
        let mut options = fs::OpenOptions::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        // Exclusive creation also rejects dangling symlinks. Never truncate an
        // existing file, including a descriptor belonging to another instance.
        let mut file = options
            .write(true)
            .create_new(true)
            .open(&path)
            .map_err(|_| "BRIDGE_CREATE")?;
        let guard = Self(path);
        file.write_all(json!({"baseUrl":base,"token":token}).to_string().as_bytes())
            .map_err(|_| "BRIDGE_WRITE")?;
        Ok(guard)
    }
}

impl Drop for BridgeFile {
    fn drop(&mut self) {
        if let Err(err) = fs::remove_file(&self.0) {
            if err.kind() != std::io::ErrorKind::NotFound {
                eprintln!("BRIDGE_CLEANUP_FAILED");
            }
        }
    }
}

fn qml_command(bridge: &Path, smoke: bool) -> Result<Command, String> {
    let url = Url::from_file_path(bridge).map_err(|_| "BRIDGE_PATH")?;
    let exe = env::current_exe().map_err(|_| "LAUNCH_PATH")?;
    let installed = exe
        .parent()
        .and_then(Path::parent)
        .ok_or("LAUNCH_PATH")?
        .join("qml/Main.qml");
    let qml = if installed.is_file() {
        installed
    } else {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("qml/Main.qml")
    };
    let mut cmd = Command::new("qmlscene");
    cmd.env("QML_XHR_ALLOW_FILE_READ", "1")
        .arg(qml)
        .arg(format!("--bridge={url}"));
    if smoke {
        cmd.arg("--smoke-test");
    } else if dump_tree() {
        cmd.arg("--dump-tree");
    }
    Ok(cmd)
}

fn dump_tree() -> bool {
    env::var_os("MHT_DUMP_TREE").is_some_and(|v| v == "1")
}

#[cfg(target_os = "linux")]
fn launch(opts: Options, root: PathBuf) -> Result<(), String> {
    use std::{os::unix::process::CommandExt, time::Instant};

    // Mir must see the original launch PID as the surface owner.
    let path = std::path::absolute(
        opts.bridge_file
            .unwrap_or_else(|| root.join(format!("bridge-{}.json", uuid::Uuid::new_v4()))),
    )
    .map_err(|_| "BRIDGE_PATH")?;
    if path.symlink_metadata().is_ok() {
        return Err("BRIDGE_CREATE".into());
    }
    let mut ui = qml_command(&path, opts.smoke_test)?;
    let mut cmd = Command::new(env::current_exe().map_err(|_| "LAUNCH_PATH")?);
    cmd.arg("--no-ui").arg("--bridge-file").arg(&path);
    if let Some(dir) = opts.data_dir {
        cmd.arg("--data-dir").arg(dir);
    }
    for (enabled, flag) in [
        (opts.seed_demo, "--seed-demo"),
        (opts.mock_webdav, "--mock-webdav"),
        (opts.smoke_test, "--smoke-test"),
    ] {
        if enabled {
            cmd.arg(flag);
        }
    }
    let parent = std::process::id();
    // Only async-signal-safe operations between fork and exec. Check for
    // parent death before prctl installed the signal as well.
    unsafe {
        cmd.pre_exec(move || {
            if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM, 0, 0, 0) == -1 {
                return Err(std::io::Error::last_os_error());
            }
            if libc::getppid() as u32 != parent {
                return Err(std::io::Error::from_raw_os_error(libc::ESRCH));
            }
            Ok(())
        });
    }
    let mut daemon = cmd.spawn().map_err(|_| "BRIDGE_LAUNCH")?;
    let deadline = Instant::now() + Duration::from_secs(10);
    let error = loop {
        match daemon.try_wait() {
            Ok(Some(_)) => return Err("BRIDGE_EXIT".into()),
            Err(_) => break "BRIDGE_WAIT",
            Ok(None) => (),
        }
        // Exclusive creation precedes the write. Wait for a complete descriptor.
        if fs::read(&path)
            .ok()
            .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok())
            .is_some_and(|v| v["token"].is_string() && v["baseUrl"].is_string())
        {
            let _ = ui.exec();
            // exec only returns on failure; the daemon owns the file on success.
            drop(BridgeFile(path));
            break "QML_LAUNCH";
        }
        if Instant::now() >= deadline {
            break "BRIDGE_TIMEOUT";
        }
        thread::sleep(Duration::from_millis(25));
    };
    let _ = daemon.kill();
    daemon.wait().map_err(|_| "BRIDGE_WAIT")?;
    Err(error.into())
}

static STOP: AtomicBool = AtomicBool::new(false);

#[cfg(unix)]
extern "C" fn stop(_: libc::c_int) {
    STOP.store(true, Ordering::Relaxed);
}

fn run(opts: Options) -> Result<(), String> {
    let root = opts.root()?;
    #[cfg(target_os = "linux")]
    if !opts.no_ui {
        return launch(opts, root);
    }
    let storage = Storage::new(root.clone())?;
    let api = Api::new(storage)?;
    let _mock = if opts.mock_webdav {
        let mock = MockWebDav::start()?;
        api.dispatch(
            "PUT",
            "/sync/config",
            json!({
                "webdavUrl":mock.url,"webdavUser":"demo","webdavPassword":"demo",
                "webdavAllowInsecure":true,"webdavAutoSyncOnChange":false,"webdavEncrypt":false
            }),
        )?;
        Some(mock)
    } else {
        None
    };
    if opts.seed_demo {
        api.seed_demo()?;
    }
    #[cfg(unix)]
    unsafe {
        libc::signal(libc::SIGTERM, stop as *const () as libc::sighandler_t);
        libc::signal(libc::SIGINT, stop as *const () as libc::sighandler_t);
    }
    let mut random = [0u8; 32];
    OsRng
        .try_fill_bytes(&mut random)
        .map_err(|_| "RANDOM_FAILED")?;
    let token = base64::Engine::encode(&base64::engine::general_purpose::URL_SAFE_NO_PAD, random);
    let base = server::start(api, &token, opts.smoke_test || dump_tree())?;
    let path = opts.bridge_file.unwrap_or_else(|| {
        if opts.no_ui {
            root.join("bridge.json")
        } else {
            root.join(format!("bridge-{}.json", uuid::Uuid::new_v4()))
        }
    });
    let bridge = BridgeFile::create(path, &base, &token)?;
    #[cfg(not(target_os = "linux"))]
    let mut ui = if opts.no_ui {
        None
    } else {
        Some(
            qml_command(&bridge.0, opts.smoke_test)?
                .spawn()
                .map_err(|_| "QML_LAUNCH")?,
        )
    };
    logging::info(&root, "rust.startup", "Bridge ready");
    while !STOP.load(Ordering::Relaxed) {
        #[cfg(not(target_os = "linux"))]
        if let Some(child) = &mut ui {
            if let Some(status) = child.try_wait().map_err(|_| "QML_WAIT")? {
                return if status.success() {
                    Ok(())
                } else {
                    Err("QML_EXIT".into())
                };
            }
        }
        if opts.no_ui && !bridge.0.exists() {
            // Headless clients may remove their descriptor to request shutdown.
            break;
        }
        thread::sleep(Duration::from_millis(100));
    }
    #[cfg(not(target_os = "linux"))]
    if let Some(mut child) = ui {
        let _ = child.kill();
        child.wait().map_err(|_| "QML_WAIT")?;
    }
    Ok(())
}

fn main() -> ExitCode {
    match Options::parse().and_then(run) {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("{}", logging::redact_sensitive(&message));
            ExitCode::FAILURE
        }
    }
}
