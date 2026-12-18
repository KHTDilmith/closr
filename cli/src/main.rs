use beside_core::identity::{load_or_generate_device_identity, TrustStore};
use beside_core::protocol::messages::{ControlMessage, ManifestEntry, TransferDecision};
use beside_core::transfer::pairing::{compute_ekm_context, run_pairing_session, PairingResult};
use beside_core::transfer::rate_limit::PairingWindow;
use beside_core::transfer::receiver::TransferReceived;
use beside_core::transfer::sender::{send_batch_with_throughput_monitor, send_text, BatchSendItem};
use beside_core::transfer::throughput::{ThroughputFloorConfig, TransferProgressEvent};
use beside_core::transport::pairing_tls::{
    create_pairing_client_tls_config, create_pairing_server_tls_config,
};
use beside_core::transport::tls::{create_client_tls_config, create_trust_store_server_tls_config};
use beside_core::{ALPN_PAIRING, ALPN_TRANSFER, PROTOCOL_VERSION};
use clap::{Parser, Subcommand};
use rustls::pki_types::ServerName;
use std::io::{self, BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::{LazyConfigAcceptor, TlsConnector};

#[derive(Parser, Debug)]
#[command(name = "beside", version, about = "Beside Local-first Sharing CLI")]
struct Cli {
    #[arg(long, default_value = ".beside", global = true)]
    config_dir: PathBuf,

    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand, Debug)]
enum Commands {
    /// Show local device identity and SPKI fingerprint
    ShowIdentity {
        #[arg(long, default_value = "Beside Device")]
        name: String,
    },
    /// Listen for incoming connections
    Listen {
        /// Bind mode: loopback (default, 127.0.0.1), lan (primary site-local IPv4), or custom <ip>
        #[arg(long, default_value = "loopback")]
        bind: String,

        #[arg(long, default_value = "127.0.0.1:4242")]
        addr: String,

        /// Port override (e.g. 4242, 4243, or 0 for ephemeral). Overrides port in --addr.
        #[arg(long)]
        port: Option<u16>,

        /// Shorthand for --bind lan
        #[arg(long)]
        lan: bool,

        #[arg(long)]
        pair: bool,

        /// Disable mDNS announcement
        #[arg(long)]
        no_mdns: bool,

        /// Test-only: Automatically confirm transfers without interactive prompting (INSECURE: DO NOT USE IN PRODUCTION)
        #[arg(long = "insecure-test-auto-confirm", default_value_t = false)]
        insecure_test_auto_confirm: bool,

        /// Output directory for received files and batches
        #[arg(long = "out-dir", alias = "save-dir", default_value = "downloads")]
        out_dir: PathBuf,
    },
    /// Discover Beside peers on the local network via mDNS
    Discover {
        /// How long to listen for discovery responses (in seconds)
        #[arg(long, default_value_t = 5)]
        timeout: u64,

        /// Filter discovery strictly by test instance ID
        #[arg(long)]
        filter_id: Option<String>,
    },
    /// Pair with a remote device at <target> (e.g. 127.0.0.1:4242)
    Pair {
        target: String,

        /// Test-only: Automatically confirm pairing without interactive prompting (INSECURE: DO NOT USE IN PRODUCTION)
        #[arg(long = "insecure-test-auto-confirm", default_value_t = false)]
        insecure_test_auto_confirm: bool,
    },
    /// Send text to a paired device at <target>
    SendText {
        target: String,
        text: String,

        #[arg(long)]
        peer: Option<String>,
    },
    /// Send file(s) or directory to a paired device at <target>
    SendFile {
        target: String,
        #[arg(required = true, num_args = 1..)]
        paths: Vec<PathBuf>,

        #[arg(long)]
        peer: Option<String>,
    },
    /// List all paired devices in the trust store
    ListPaired,
    /// Revoke pairing for a device by its fingerprint
    Revoke { fingerprint: String },
    /// Run adversarial security tests against a live Beside peer (phone or PC)
    TestAdversarial {
        target: String,
        #[arg(long)]
        peer: Option<String>,
    },
    /// Generate a new Ed25519 vendor keypair for signing Beside Pro offline license certificates
    GenerateVendorKeypair,
    /// Sign an offline Beside Pro license certificate bound to a device SPKI fingerprint
    SignOfflineLicense {
        /// 64-char hex Ed25519 private seed (or set BESIDE_VENDOR_PRIVATE_KEY_HEX)
        #[arg(long)]
        vendor_seed_hex: Option<String>,

        /// License Key ID (e.g. BESIDE-PRO-XXXX-XXXX-XXXX)
        #[arg(long)]
        license_id: String,

        /// Target device 64-char hex SHA-256 SPKI fingerprint
        #[arg(long)]
        device_fingerprint: String,

        /// Optional expiration Unix timestamp in seconds (omit for lifetime license)
        #[arg(long)]
        expires_at: Option<u64>,

        /// Optional output file path to write the signed pro_license.json
        #[arg(long)]
        out: Option<PathBuf>,
    },
    /// Show the local Beside Free / Beside Pro license status for --config-dir
    LicenseStatus,
    /// [Team] Generate an Ed25519 admin keypair used to sign organisation transfer policies
    GenerateAdminKeypair,
    /// [Team] Sign a transfer policy JSON file with the organisation admin seed
    PolicySign {
        /// Policy JSON (see docs/TEAM_MODE.md)
        #[arg(long)]
        policy_file: PathBuf,
        /// 64-char hex admin seed (or set CLOSR_ADMIN_SEED_HEX)
        #[arg(long)]
        admin_seed_hex: Option<String>,
        /// Output path for managed_policy.json
        #[arg(long)]
        out: PathBuf,
    },
    /// [Team] Show whether this device is managed and which policy is active
    PolicyShow,
    /// [Team] Verify the tamper-evident audit log hash chain
    AuditVerify {
        #[arg(long)]
        log: Option<PathBuf>,
        /// Optional anchor "<seq>:<hash>" saved earlier to detect truncation
        #[arg(long)]
        anchor: Option<String>,
    },
    /// [Team] Export the (verified) audit log as CSV
    AuditExport {
        #[arg(long)]
        log: Option<PathBuf>,
        #[arg(long)]
        out: Option<PathBuf>,
    },
    /// [Personal] Preview where Smart Inbox would file a received file
    InboxPreview {
        file_name: String,
        #[arg(long, default_value = "My Phone")]
        peer: String,
    },
}

fn get_device_name(config_dir: &Path, default: &str) -> String {
    let name_file = config_dir.join("device_name.txt");
    if let Ok(name) = std::fs::read_to_string(&name_file) {
        let trimmed = name.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    default.to_string()
}

fn set_device_name(config_dir: &Path, name: &str) {
    let name_file = config_dir.join("device_name.txt");
    let _ = std::fs::write(name_file, name);
}

fn collect_batch_items(
    paths: &[PathBuf],
) -> Result<Vec<BatchSendItem>, Box<dyn std::error::Error>> {
    let mut items = Vec::new();

    fn scan_dir(
        dir: &Path,
        base: &Path,
        items: &mut Vec<BatchSendItem>,
    ) -> Result<(), Box<dyn std::error::Error>> {
        for entry in std::fs::read_dir(dir)? {
            let entry = entry?;
            let path = entry.path();
            let ft = entry.file_type()?;
            if ft.is_dir() {
                scan_dir(&path, base, items)?;
            } else if ft.is_file() {
                let rel = path
                    .strip_prefix(base)?
                    .to_string_lossy()
                    .replace('\\', "/");
                let meta = entry.metadata()?;
                let mtime = meta
                    .modified()
                    .ok()
                    .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_secs());
                items.push(BatchSendItem {
                    relpath: rel,
                    full_path: path,
                    size: meta.len(),
                    mtime,
                });
            }
        }
        Ok(())
    }

    for p in paths {
        if p.is_dir() {
            let base = p.parent().unwrap_or(p);
            scan_dir(p, base, &mut items)?;
        } else if p.is_file() {
            let leaf = p
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_string();
            let meta = std::fs::metadata(p)?;
            let mtime = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_secs());
            items.push(BatchSendItem {
                relpath: leaf.replace('\\', "/"),
                full_path: p.clone(),
                size: meta.len(),
                mtime,
            });
        } else {
            return Err(format!("Path does not exist: {}", p.display()).into());
        }
    }

    // Ensure all relpaths use canonical '/' and reject duplicate relative paths
    let mut seen_paths = std::collections::HashSet::new();
    for item in &mut items {
        item.relpath = item.relpath.replace('\\', "/");
        if !seen_paths.insert(item.relpath.clone()) {
            return Err(format!(
                "Batch contains duplicate relative path '{}'. Each entry in a batch must be unique.",
                item.relpath
            )
            .into());
        }
    }

    Ok(items)
}

fn prompt_confirm(prompt: &str, insecure_test_auto_confirm: bool) -> bool {
    if insecure_test_auto_confirm && cfg!(any(test, debug_assertions, feature = "test-helpers")) {
        println!("{} [auto-confirmed (insecure test mode)]", prompt);
        return true;
    }
    print!("{} [y/N]: ", prompt);
    let _ = io::stdout().flush();
    let mut line = String::new();
    let stdin = io::stdin();
    let mut reader = stdin.lock();
    if reader.read_line(&mut line).is_ok() {
        let trimmed = line.trim().to_lowercase();
        trimmed == "y" || trimmed == "yes"
    } else {
        false
    }
}

fn resolve_peer_fingerprint(
    store: &TrustStore,
    explicit_peer: Option<String>,
) -> Result<String, String> {
    if let Some(fp) = explicit_peer {
        let fp_clean = fp.trim().to_lowercase();
        if store.is_paired(&fp_clean) {
            return Ok(fp_clean);
        } else {
            return Err(format!(
                "Peer fingerprint {} is not in the trust store. Pair first.",
                fp_clean
            ));
        }
    }

    let peers = store.list_peers();
    if peers.is_empty() {
        return Err(
            "No paired devices found in trust store. Run 'beside pair <target>' first.".into(),
        );
    }
    if peers.len() == 1 {
        return Ok(peers[0].fingerprint.clone());
    }
    Err("Multiple paired peers found. Specify the target peer with --peer <fingerprint>.".into())
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let cli = Cli::parse();
    std::fs::create_dir_all(&cli.config_dir)?;

    let store_path = cli.config_dir.join("trust_store.json");

    match cli.command {
        Commands::ShowIdentity { name } => {
            set_device_name(&cli.config_dir, &name);
            let cert = load_or_generate_device_identity(&cli.config_dir, &name)?;
            println!("================ BESIDE DEVICE IDENTITY ================");
            println!("Device Name: {}", name);
            println!("Fingerprint: {}", cert.fingerprint);
            println!("Config Dir:  {}", cli.config_dir.display());
            println!("========================================================");
        }

        Commands::ListPaired => {
            let store = TrustStore::load_or_create(&store_path)?;
            let peers = store.list_peers();
            if peers.is_empty() {
                println!("No paired devices in trust store.");
            } else {
                println!("Paired Devices ({}):", peers.len());
                for (idx, peer) in peers.iter().enumerate() {
                    println!(
                        "  [{}] Name: {}\n      Fingerprint: {}\n      State: {:?}\n",
                        idx + 1,
                        peer.device_name,
                        peer.fingerprint,
                        peer.state
                    );
                }
            }
        }

        Commands::Revoke { fingerprint } => {
            let mut store = TrustStore::load_or_create(&store_path)?;
            let fp_clean = fingerprint.trim().to_lowercase();
            if store.revoke(&fp_clean) {
                store.save()?;
                println!("Successfully revoked peer {}.", fp_clean);
            } else {
                println!("Device {} was not found in trust store.", fp_clean);
            }
        }

        Commands::Pair {
            target,
            insecure_test_auto_confirm,
        } => {
            if insecure_test_auto_confirm
                && !cfg!(any(test, debug_assertions, feature = "test-helpers"))
            {
                return Err("--insecure-test-auto-confirm is disabled in release builds without test-helpers".into());
            }
            let dev_name = get_device_name(&cli.config_dir, "Beside Client");
            let cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            let mut store = TrustStore::load_or_create(&store_path)?;

            println!(
                "Connecting to {} for pairing (ALPN: beside-pair/1)...",
                target
            );
            let tcp_stream =
                tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&target))
                    .await
                    .map_err(|_| {
                        std::io::Error::new(
                            std::io::ErrorKind::TimedOut,
                            "Connection timed out after 10s",
                        )
                    })??;
            let _ = tcp_stream.set_nodelay(true);

            let peer_fp_holder = Arc::new(Mutex::new(None));
            let client_cfg = create_pairing_client_tls_config(&cert, peer_fp_holder.clone())?;
            let connector = TlsConnector::from(Arc::new(client_cfg));

            let server_name = ServerName::try_from("localhost")?.to_owned();
            let tls_stream = connector.connect(server_name, tcp_stream).await?;

            let peer_fingerprint = peer_fp_holder
                .lock()
                .unwrap()
                .clone()
                .ok_or("Failed to capture server certificate fingerprint")?;

            let label = b"EXPORTER-beside-pairing-v1";
            let context = compute_ekm_context(&cert.fingerprint, &peer_fingerprint);
            let mut ekm = [0u8; 32];
            tls_stream
                .get_ref()
                .1
                .export_keying_material(&mut ekm, label, Some(&context))
                .map_err(|e| format!("Failed to export keying material: {}", e))?;

            let peer_fp_for_session = peer_fingerprint.clone();
            let confirm_cb = move |prompt: beside_core::transfer::pairing::PairingPrompt| {
                println!("\n========================================================");
                println!("PAIRING VERIFICATION");
                println!("Remote Device: {}", prompt.peer_device_name);
                println!("Fingerprint:   {}", peer_fingerprint);
                println!("8-Digit Code:  {}", prompt.sas_code);
                if let Some(ref old_fp) = prompt.replace_target_fingerprint {
                    println!("\nWARNING: This device previously had fingerprint: {}", old_fp);
                    println!("Confirming will REPLACE the previous paired key with the new one.");
                }
                println!("Compare the 8-digit code with the code on the other screen.");
                println!("========================================================");

                let confirmed = prompt_confirm("Confirm pairing?", insecure_test_auto_confirm);
                async move { confirmed }
            };

            let local_dev_id = beside_core::identity::device_id::get_or_load_device_id(&cli.config_dir)
                .unwrap_or_else(|_| uuid::Uuid::new_v4());

            let result = run_pairing_session(
                tls_stream,
                &dev_name,
                &cert.fingerprint,
                &peer_fp_for_session,
                ekm,
                &mut store,
                local_dev_id,
                confirm_cb,
            )
            .await?;

            match result {
                PairingResult::Success {
                    peer_fingerprint,
                    peer_device_name,
                } => {
                    println!(
                        "\n>>> SUCCESS: Paired with {} ({})",
                        peer_device_name, peer_fingerprint
                    );
                }
                PairingResult::DeclinedLocally => {
                    println!("\n>>> Pairing was declined locally.");
                }
                PairingResult::DeclinedByPeer => {
                    println!("\n>>> Pairing was declined by remote peer.");
                }
                PairingResult::Cancelled => {
                    println!("\n>>> Pairing was cancelled.");
                }
            }
        }

        Commands::Listen {
            bind,
            addr,
            port,
            lan,
            pair,
            no_mdns,
            insecure_test_auto_confirm,
            out_dir,
        } => {
            if insecure_test_auto_confirm
                && !cfg!(any(test, debug_assertions, feature = "test-helpers"))
            {
                return Err("--insecure-test-auto-confirm is disabled in release builds without test-helpers".into());
            }
            let save_dir = out_dir;
            let dev_name = get_device_name(&cli.config_dir, "Beside Listener");
            let cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            std::fs::create_dir_all(&save_dir)?;

            let bind_mode_str = if lan {
                "lan"
            } else if bind != "loopback" {
                &bind
            } else if addr != "127.0.0.1:4242" {
                addr.split(':').next().unwrap_or("loopback")
            } else {
                "loopback"
            };

            let bind_mode =
                <beside_core::net::BindMode as std::str::FromStr>::from_str(bind_mode_str)?;
            let enumerator = beside_core::net::SystemInterfaceEnumerator;
            let bind_ip = beside_core::net::resolve_bind_ip(&bind_mode, &enumerator)?;

            let bind_port = port.unwrap_or_else(|| {
                addr.split(':')
                    .next_back()
                    .and_then(|p| p.parse().ok())
                    .unwrap_or(4242)
            });

            let socket_addr = std::net::SocketAddr::new(bind_ip, bind_port);
            let listener = TcpListener::bind(&socket_addr).await?;
            let local_addr = listener.local_addr()?;
            let bound_ip = local_addr.ip();
            let bound_port = local_addr.port();

            let pairing_window = if pair {
                println!("========================================================");
                println!("Beside Listener: {}", dev_name);
                println!("Fingerprint:     {}", cert.fingerprint);
                println!("Bound to:        {}", local_addr);
                println!("Pairing Window:  OPEN for 60 seconds (EXACTLY 1 ATTEMPT)");
                println!("========================================================");
                Some(Arc::new(PairingWindow::new(Duration::from_secs(60))))
            } else {
                println!("========================================================");
                println!("Beside Listener: {}", dev_name);
                println!("Fingerprint:     {}", cert.fingerprint);
                println!("Bound to:        {}", local_addr);
                println!("Mode:            TRANSFERS ONLY (Pairing window closed)");
                println!("========================================================");
                None
            };

            let _mdns_reg = if !no_mdns {
                match beside_core::discovery::DiscoveryService::new() {
                    Ok(disc) => {
                        println!("Advertising via mDNS: \"{}\" at {}", dev_name, local_addr);
                        match disc.register_advertisement(
                            &dev_name,
                            &cert.fingerprint,
                            bound_ip,
                            bound_port,
                            pair,
                            None,
                        ) {
                            Ok(reg) => Some(reg),
                            Err(e) => {
                                eprintln!("Warning: Failed to register mDNS advertisement (UDP 5353 blocked or unavailable): {}", e);
                                None
                            }
                        }
                    }
                    Err(e) => {
                        eprintln!("Warning: Failed to initialize mDNS service (UDP 5353 blocked or unavailable): {}", e);
                        None
                    }
                }
            } else {
                println!("mDNS advertisement: DISABLED (--no-mdns specified)");
                None
            };

            let store_path_for_loop = store_path.clone();

            loop {
                let (tcp_stream, remote_addr) = listener.accept().await?;
                let _ = tcp_stream.set_nodelay(true);
                let window_opt = pairing_window.clone();
                let cert_clone = cert.clone();
                let dev_name_clone = dev_name.clone();
                let store_path_clone = store_path_for_loop.clone();
                let save_dir_clone = save_dir.clone();

                tokio::spawn(async move {
                    let acceptor =
                        LazyConfigAcceptor::new(rustls::server::Acceptor::default(), tcp_stream);
                    let start_handshake = match acceptor.await {
                        Ok(h) => h,
                        Err(e) => {
                            eprintln!("[{}] ClientHello parse error: {}", remote_addr, e);
                            return;
                        }
                    };

                    let client_alpn = start_handshake
                        .client_hello()
                        .alpn()
                        .and_then(|mut it| it.next().map(|b| b.to_vec()));

                    if client_alpn.as_deref() == Some(ALPN_PAIRING) {
                        // Pairing connection attempt
                        let is_allowed = window_opt
                            .as_ref()
                            .map(|w| w.claim_attempt())
                            .unwrap_or(false);

                        if !is_allowed {
                            eprintln!(
                                "[{}] Rejected pairing connection: pairing window is closed or already used",
                                remote_addr
                            );
                            drop(start_handshake);
                            return;
                        }

                        println!(
                            "[{}] Accepted pairing attempt. Negotiating TLS 1.3...",
                            remote_addr
                        );
                        let peer_fp_holder = Arc::new(Mutex::new(None));
                        let server_cfg = match create_pairing_server_tls_config(
                            &cert_clone,
                            peer_fp_holder.clone(),
                        ) {
                            Ok(cfg) => cfg,
                            Err(e) => {
                                eprintln!("Failed to create pairing server TLS config: {}", e);
                                return;
                            }
                        };

                        let tls_stream = match start_handshake
                            .into_stream(Arc::new(server_cfg))
                            .await
                        {
                            Ok(s) => s,
                            Err(e) => {
                                eprintln!("[{}] Pairing TLS handshake failed: {}", remote_addr, e);
                                return;
                            }
                        };

                        let peer_fp = peer_fp_holder.lock().unwrap().clone().unwrap_or_default();
                        let label = b"EXPORTER-beside-pairing-v1";
                        let context = compute_ekm_context(&cert_clone.fingerprint, &peer_fp);
                        let mut ekm = [0u8; 32];
                        if let Err(e) = tls_stream.get_ref().1.export_keying_material(
                            &mut ekm,
                            label,
                            Some(&context),
                        ) {
                            eprintln!("Failed to export keying material: {}", e);
                            return;
                        }

                        let peer_fp_for_cb = peer_fp.clone();
                        let confirm_cb = move |prompt: beside_core::transfer::pairing::PairingPrompt| {
                            println!("\n========================================================");
                            println!("INCOMING PAIRING REQUEST");
                            println!("From Device:  {}", prompt.peer_device_name);
                            println!("Fingerprint:  {}", peer_fp_for_cb);
                            println!("8-Digit Code: {}", prompt.sas_code);
                            if let Some(ref old_fp) = prompt.replace_target_fingerprint {
                                println!("\nWARNING: This device previously had fingerprint: {}", old_fp);
                                println!("Confirming will REPLACE the previous paired key with the new one.");
                            }
                            println!("Compare the 8-digit code with the code on the other screen.");
                            println!("========================================================");
                            let confirmed =
                                prompt_confirm("Confirm pairing?", insecure_test_auto_confirm);
                            async move { confirmed }
                        };

                        let mut local_store = match TrustStore::load_or_create(&store_path_clone) {
                            Ok(s) => s,
                            Err(e) => {
                                eprintln!("Failed to load trust store: {}", e);
                                return;
                            }
                        };
                        let config_dir_for_pairing = store_path_clone.parent().unwrap_or_else(|| std::path::Path::new("."));
                        let local_dev_id = beside_core::identity::device_id::get_or_load_device_id(config_dir_for_pairing)
                            .unwrap_or_else(|_| uuid::Uuid::new_v4());
                        let res = run_pairing_session(
                            tls_stream,
                            &dev_name_clone,
                            &cert_clone.fingerprint,
                            &peer_fp,
                            ekm,
                            &mut local_store,
                            local_dev_id,
                            confirm_cb,
                        )
                        .await;

                        match res {
                            Ok(PairingResult::Success {
                                peer_fingerprint,
                                peer_device_name,
                            }) => {
                                println!(
                                    "\n>>> SUCCESS: Paired with {} ({})",
                                    peer_device_name, peer_fingerprint
                                );
                            }
                            Ok(PairingResult::DeclinedLocally) => {
                                println!("\n>>> Pairing was declined locally.");
                            }
                            Ok(PairingResult::DeclinedByPeer) => {
                                println!("\n>>> Pairing was declined by remote peer.");
                            }
                            Ok(PairingResult::Cancelled) => {
                                println!("\n>>> Pairing was cancelled.");
                            }
                            Err(e) => {
                                eprintln!("\n>>> Pairing failed: {}", e);
                            }
                        }
                    } else if client_alpn.as_deref() == Some(ALPN_TRANSFER) {
                        // Transfer connection: check trust store dynamically on disk
                        let check_path = store_path_clone.clone();
                        let check_fn = Arc::new(move |fp: &str| {
                            if let Ok(store) = TrustStore::load_or_create(&check_path) {
                                store.is_paired(fp)
                            } else {
                                false
                            }
                        });

                        let server_cfg =
                            match create_trust_store_server_tls_config(&cert_clone, check_fn) {
                                Ok(cfg) => cfg,
                                Err(e) => {
                                    eprintln!("Failed to create transfer server config: {}", e);
                                    return;
                                }
                            };

                        let mut tls_stream =
                            match start_handshake.into_stream(Arc::new(server_cfg)).await {
                                Ok(s) => s,
                                Err(e) => {
                                    eprintln!(
                                        "[{}] Transfer TLS handshake rejected: {}",
                                        remote_addr, e
                                    );
                                    return;
                                }
                            };

                        println!("[{}] Paired device connected for transfer.", remote_addr);
                        // ---- Team policy + audit (no-ops on personal / unmanaged devices) ----
                        let config_dir_for_policy = store_path_clone
                            .parent()
                            .map(|p| p.to_path_buf())
                            .unwrap_or_else(|| PathBuf::from("."));
                        let policy = beside_core::policy::load_managed_policy(&config_dir_for_policy);
                        let audit = if policy.is_managed() {
                            beside_core::audit::AuditLog::open(&config_dir_for_policy.join("audit.jsonl"))
                                .map_err(|e| eprintln!("[audit] disabled: {}", e))
                                .ok()
                                .map(Arc::new)
                        } else {
                            None
                        };
                        let remote_fp = tls_stream
                            .get_ref()
                            .1
                            .peer_certificates()
                            .and_then(|c| c.first())
                            .and_then(|c| beside_core::crypto::fingerprint::extract_spki_der(c.as_ref()).ok())
                            .map(beside_core::crypto::fingerprint::compute_spki_fingerprint)
                            .unwrap_or_default();
                        let log_event = {
                            let audit = audit.clone();
                            let fp = remote_fp.clone();
                            move |kind: &str, detail: &str, outcome: &str| {
                                if let Some(a) = &audit {
                                    let _ = a.append(kind, Some(&fp), None, detail, outcome);
                                }
                            }
                        };
                        let now = beside_core::policy::now_unix_secs();

                        // Prompts block on stdin, so run them via block_in_place to keep the async
                        // runtime (and other peers' transfers) responsive while the user decides.
                        let approve_text = {
                            let (policy, fp, log) = (policy.clone(), remote_fp.clone(), log_event.clone());
                            move |_id, size: u64, preview: &str| {
                                if let Err(v) = policy.evaluate_text(&fp, size as usize, now) {
                                    println!("\n>>> Text REJECTED by organisation policy: {}", v);
                                    log("text_rejected", &v.to_string(), "denied_by_policy");
                                    return TransferDecision::Decline;
                                }
                                println!("\n================ INCOMING TEXT TRANSFER ================");
                                println!("Size:    {} bytes", size);
                                println!("Preview: {}", preview);
                                println!("========================================================");
                                let ok = tokio::task::block_in_place(|| {
                                    prompt_confirm("Accept incoming text?", insecure_test_auto_confirm)
                                });
                                log("text_offer", &format!("{} bytes", size), if ok { "accepted" } else { "declined" });
                                if ok { TransferDecision::Accept } else { TransferDecision::Decline }
                            }
                        };

                        let approve_file = {
                            let (policy, fp, log) = (policy.clone(), remote_fp.clone(), log_event.clone());
                            move |_id, name: &str, size: u64| {
                                if let Err(v) = policy.evaluate_file(&fp, name, size, now) {
                                    println!("\n>>> File REJECTED by organisation policy: {}", v);
                                    log("file_rejected", &format!("{} ({} bytes): {}", name, size, v), "denied_by_policy");
                                    return TransferDecision::Decline;
                                }
                                println!("\n================ INCOMING FILE TRANSFER ================");
                                println!("File:    {}", name);
                                println!("Size:    {} bytes ({:.2} MB)", size, size as f64 / (1024.0 * 1024.0));
                                println!("========================================================");
                                let ok = tokio::task::block_in_place(|| {
                                    prompt_confirm("Accept incoming file?", insecure_test_auto_confirm)
                                });
                                log("file_offer", &format!("{} ({} bytes)", name, size), if ok { "accepted" } else { "declined" });
                                if ok { TransferDecision::Accept } else { TransferDecision::Decline }
                            }
                        };

                        let approve_batch = {
                            let (policy, fp, log) = (policy.clone(), remote_fp.clone(), log_event.clone());
                            move |_id, count: u32, total: u64, manifest: &[beside_core::protocol::messages::ManifestEntry]| {
                                let entries: Vec<(String, u64)> =
                                    manifest.iter().map(|m| (m.relpath.clone(), m.size)).collect();
                                if let Err(v) = policy.evaluate_batch(&fp, &entries, now) {
                                    println!("\n>>> Batch REJECTED by organisation policy: {}", v);
                                    log("batch_rejected", &format!("{} files, {} bytes: {}", count, total, v), "denied_by_policy");
                                    return TransferDecision::Decline;
                                }
                                println!("\n================ INCOMING BATCH TRANSFER ================");
                                println!("Files:   {}", count);
                                println!("Size:    {} bytes ({:.2} MB)", total, total as f64 / (1024.0 * 1024.0));
                                for m in manifest.iter().take(10) {
                                    println!("  - {} ({} bytes)", m.relpath, m.size);
                                }
                                if manifest.len() > 10 {
                                    println!("  ... and {} more", manifest.len() - 10);
                                }
                                println!("=========================================================");
                                let ok = tokio::task::block_in_place(|| {
                                    prompt_confirm("Accept incoming batch?", insecure_test_auto_confirm)
                                });
                                log("batch_offer", &format!("{} files, {} bytes", count, total), if ok { "accepted" } else { "declined" });
                                if ok { TransferDecision::Accept } else { TransferDecision::Decline }
                            }
                        };

                        let available_storage =
                            beside_core::file_io::query_available_disk_space(&save_dir_clone);
                        let inbox = beside_core::smart_inbox::SmartInboxConfig::load(&config_dir_for_policy);
                        match beside_core::transfer::receiver::receive_transfer_with_batch_approval(
                            &mut tls_stream,
                            &save_dir_clone,
                            available_storage,
                            approve_text,
                            approve_file,
                            approve_batch,
                            None,
                            Duration::from_secs(beside_core::STALLED_STREAM_TIMEOUT_SECS),
                            None,
                            None,
                        )
                        .await
                        {
                            Ok(TransferReceived::Text(text)) => {
                                log_event("text_received", &format!("{} bytes", text.len()), "success");
                                println!("\n--- RECEIVED TEXT ---");
                                println!("{}", text);
                                println!("---------------------");
                            }
                            Ok(TransferReceived::File(saved_path)) => {
                                let saved_path = match inbox
                                    .organize(&save_dir_clone, &saved_path, "", now)
                                    .await
                                {
                                    Ok(p) => p,
                                    Err(e) => {
                                        eprintln!("[smart-inbox] left file in place: {}", e);
                                        saved_path
                                    }
                                };
                                log_event("file_received", &saved_path.display().to_string(), "success");
                                println!("\n>>> FILE SAVED: {}", saved_path.display());
                            }
                            Ok(TransferReceived::Batch(batch_res)) => {
                                log_event(
                                    "batch_received",
                                    &format!("{}/{} files", batch_res.succeeded_files, batch_res.total_files),
                                    if batch_res.failed_files.is_empty() { "success" } else { "partial" },
                                );
                                println!(
                                    "\n>>> BATCH TRANSFER COMPLETED: {}/{} files succeeded",
                                    batch_res.succeeded_files, batch_res.total_files
                                );
                                if !batch_res.failed_files.is_empty() {
                                    println!("Failed files:");
                                    for f in &batch_res.failed_files {
                                        println!(" - {}: {}", f.relpath, f.error);
                                    }
                                }
                            }
                            Ok(TransferReceived::Declined) => {
                                println!("\n>>> Transfer was declined.");
                            }
                            Err(e) => {
                                log_event("transfer_error", &e.to_string(), "failed");
                                eprintln!("\n>>> Transfer error: {}", e);
                            }
                        }
                    } else {
                        eprintln!(
                            "[{}] Unrecognized ALPN protocol: {:?}",
                            remote_addr, client_alpn
                        );
                    }
                });
            }
        }

        Commands::SendText { target, text, peer } => {
            let dev_name = get_device_name(&cli.config_dir, "Beside Client");
            let cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            let store = TrustStore::load_or_create(&store_path)?;

            let peer_fp = resolve_peer_fingerprint(&store, peer)?;
            println!("Connecting to paired peer {} at {}...", peer_fp, target);

            let tcp_stream =
                tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&target))
                    .await
                    .map_err(|_| {
                        std::io::Error::new(
                            std::io::ErrorKind::TimedOut,
                            "Connection timed out after 10s",
                        )
                    })??;
            let _ = tcp_stream.set_nodelay(true);
            let client_cfg = create_client_tls_config(&cert, &peer_fp)?;
            let connector = TlsConnector::from(Arc::new(client_cfg));

            let server_name = ServerName::try_from("localhost")?.to_owned();
            let mut tls_stream = connector.connect(server_name, tcp_stream).await?;

            println!("Sending text ({} bytes)...", text.len());
            match send_text(&mut tls_stream, &text).await {
                Ok(_) => println!(">>> Text sent successfully!"),
                Err(e) => eprintln!(">>> Send text failed: {}", e),
            }
        }

        Commands::SendFile {
            target,
            paths,
            peer,
        } => {
            let items = collect_batch_items(&paths)?;
            if items.is_empty() {
                return Err("No files found to send".into());
            }

            let total_bytes: u64 = items.iter().map(|i| i.size).sum();
            println!(
                "Prepared batch of {} file(s) ({:.2} MB):",
                items.len(),
                total_bytes as f64 / (1024.0 * 1024.0)
            );
            for (idx, item) in items.iter().take(5).enumerate() {
                println!("  [{}] {} ({} bytes)", idx + 1, item.relpath, item.size);
            }
            if items.len() > 5 {
                println!("  ... and {} more file(s)", items.len() - 5);
            }

            let dev_name = get_device_name(&cli.config_dir, "Beside Client");
            let cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            let store = TrustStore::load_or_create(&store_path)?;

            let peer_fp = resolve_peer_fingerprint(&store, peer)?;
            println!("Connecting to paired peer {} at {}...", peer_fp, target);

            let tcp_stream =
                tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&target))
                    .await
                    .map_err(|_| {
                        std::io::Error::new(
                            std::io::ErrorKind::TimedOut,
                            "Connection timed out after 10s",
                        )
                    })??;
            let _ = tcp_stream.set_nodelay(true);
            let client_cfg = create_client_tls_config(&cert, &peer_fp)?;
            let connector = TlsConnector::from(Arc::new(client_cfg));

            let server_name = ServerName::try_from("localhost")?.to_owned();
            let mut tls_stream = connector.connect(server_name, tcp_stream).await?;

            let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel();
            let start_time = Instant::now();
            let progress_task = tokio::spawn(async move {
                let mut last_print = Instant::now();
                let mut last_bytes = 0u64;
                while let Some(event) = event_rx.recv().await {
                    match event {
                        TransferProgressEvent::Progress {
                            bytes_transferred,
                            total_bytes,
                        } => {
                            let now = Instant::now();
                            if now.duration_since(last_print) >= Duration::from_millis(500)
                                || bytes_transferred == total_bytes
                            {
                                let elapsed = start_time.elapsed().as_secs_f64().max(0.001);
                                let window_elapsed =
                                    now.duration_since(last_print).as_secs_f64().max(0.001);
                                let delta_bytes = bytes_transferred.saturating_sub(last_bytes);
                                let current_speed =
                                    (delta_bytes as f64 / (1024.0 * 1024.0)) / window_elapsed;
                                let avg_speed =
                                    (bytes_transferred as f64 / (1024.0 * 1024.0)) / elapsed;
                                let pct = if total_bytes > 0 {
                                    (bytes_transferred as f64 / total_bytes as f64) * 100.0
                                } else {
                                    0.0
                                };
                                let mb = bytes_transferred as f64 / (1024.0 * 1024.0);
                                let total_mb = total_bytes as f64 / (1024.0 * 1024.0);

                                print!(
                                    "\rProgress: {:.1} / {:.1} MB ({:.1}%) | Speed: {:.2} MB/s (avg: {:.2} MB/s)",
                                    mb, total_mb, pct, current_speed, avg_speed
                                );
                                let _ = std::io::stdout().flush();
                                last_print = now;
                                last_bytes = bytes_transferred;
                            }
                        }
                        TransferProgressEvent::SluggishStream {
                            consecutive_breaches,
                            current_speed_bps,
                            ..
                        } => {
                            println!(
                                "\n⚠️ Sluggish stream warning: speed {:.2} MB/s (breach {}/2)",
                                current_speed_bps as f64 / (1024.0 * 1024.0),
                                consecutive_breaches
                            );
                        }
                    }
                }
            });

            let res = send_batch_with_throughput_monitor(
                &mut tls_stream,
                items,
                None,
                Duration::from_secs(15),
                Some(ThroughputFloorConfig::default()),
                Some(event_tx),
            )
            .await;

            let _ = progress_task.await;
            println!();

            match res {
                Ok(batch_res) => {
                    let total_secs = start_time.elapsed().as_secs_f64();
                    let avg_speed =
                        (total_bytes as f64 / (1024.0 * 1024.0)) / total_secs.max(0.001);
                    println!(
                        ">>> Batch sent successfully! Duration: {:.2}s, Avg Speed: {:.2} MB/s ({} succeeded, {} failed)",
                        total_secs, avg_speed, batch_res.succeeded_files, batch_res.failed_files.len()
                    );
                    if !batch_res.failed_files.is_empty() {
                        println!("Failed files:");
                        for f in &batch_res.failed_files {
                            println!(" - {}: {}", f.relpath, f.error);
                        }
                    }
                }
                Err(e) => eprintln!(">>> Send batch failed: {}", e),
            }
        }

        Commands::Discover { timeout, filter_id } => {
            let trust_store = TrustStore::load_or_create(&store_path).ok();
            let disc = beside_core::discovery::DiscoveryService::new()?;
            println!(
                "Browsing for Beside peers on local network (timeout: {}s)...",
                timeout
            );
            let peers = disc.browse(Duration::from_secs(timeout), filter_id.as_deref())?;

            if peers.is_empty() {
                println!("No Beside peers discovered.");
            } else {
                println!("Discovered {} Beside peer(s):", peers.len());
                for peer in &peers {
                    let trust_status = if let Some(ref store) = trust_store {
                        if store.is_paired(&peer.spki_fingerprint) {
                            "Paired"
                        } else {
                            "Unknown"
                        }
                    } else {
                        "Unknown"
                    };

                    let addrs: Vec<String> = peer.addresses.iter().map(|a| a.to_string()).collect();
                    let addr_str = if addrs.is_empty() {
                        format!("127.0.0.1:{}", peer.port)
                    } else {
                        format!("{}:{}", addrs[0], peer.port)
                    };

                    let pairing_str = if peer.pairing_open { "Open" } else { "Closed" };

                    println!("- \"{}\" at {}", peer.device_name, addr_str);
                    println!(
                        "  Fingerprint: {} (advertised, unverified until handshake)",
                        peer.spki_fingerprint
                    );
                    println!(
                        "  Trust: {} | Pairing: {} | Protocol: v{}",
                        trust_status, pairing_str, peer.protocol_version
                    );
                }
            }
        }

        Commands::TestAdversarial { target, peer } => {
            if !cfg!(any(test, debug_assertions, feature = "test-helpers")) {
                return Err(
                    "test-adversarial is disabled in release builds without test-helpers".into(),
                );
            }
            println!("================ BESIDE ADVERSARIAL TEST SUITE ================");
            println!("Target Peer Address: {}", target);
            println!("Testing protocol security boundaries against live peer...\n");

            // Attack 0: Rogue/Unpaired Device TLS Handshake
            print!("1. Testing Unpaired / Rogue Certificate handshake rejection... ");
            std::io::stdout().flush().ok();
            let rogue_cert = beside_core::crypto::cert::DeviceCert::generate("Rogue Attacker")?;
            let dummy_fp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
            let rogue_client_cfg = create_client_tls_config(&rogue_cert, dummy_fp);
            let handshake_rejected =
                match tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&target))
                    .await
                    .map_err(|_| {
                        std::io::Error::new(
                            std::io::ErrorKind::TimedOut,
                            "Connection timed out after 10s",
                        )
                    })
                    .and_then(|r| r)
                {
                    Ok(tcp) => {
                        let connector = TlsConnector::from(Arc::new(rogue_client_cfg?));
                        let server_name = ServerName::try_from("localhost")?.to_owned();
                        connector.connect(server_name, tcp).await.is_err()
                    }
                    Err(e) => {
                        println!("[SKIP] Could not connect to {}: {}", target, e);
                        return Ok(());
                    }
                };
            if handshake_rejected {
                println!("[PASS] Rogue/unpaired certificate rejected at TLS layer.");
            } else {
                println!("[FAIL] Peer accepted rogue TLS certificate!");
            }

            // For application-layer attack tests, paired peer credentials are required
            let dev_name = get_device_name(&cli.config_dir, "Beside Tester");
            let cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            let store = TrustStore::load_or_create(&store_path)?;
            let peer_fp = match resolve_peer_fingerprint(&store, peer) {
                Ok(fp) => fp,
                Err(e) => {
                    println!("\n[INFO] To test application-layer attacks (traversal, reserved name, BiDi, etc.), the peer must be paired with this CLI.");
                    println!("       Reason: {}", e);
                    println!("===============================================================");
                    return Ok(());
                }
            };

            async fn connect_paired(
                target: &str,
                cert: &beside_core::crypto::cert::DeviceCert,
                peer_fp: &str,
            ) -> Result<tokio_rustls::client::TlsStream<TcpStream>, Box<dyn std::error::Error>>
            {
                let tcp = tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(target))
                    .await
                    .map_err(|_| {
                        std::io::Error::new(
                            std::io::ErrorKind::TimedOut,
                            "Connection timed out after 10s",
                        )
                    })??;
                let _ = tcp.set_nodelay(true);
                let client_cfg = create_client_tls_config(cert, peer_fp)?;
                let connector = TlsConnector::from(Arc::new(client_cfg));
                let server_name = ServerName::try_from("localhost")?.to_owned();
                let tls = connector.connect(server_name, tcp).await?;
                Ok(tls)
            }

            // Attack 1: Directory Traversal
            print!("2. Testing Path Traversal attack (../../adversarial_pwnd.txt)... ");
            std::io::stdout().flush().ok();
            match connect_paired(&target, &cert, &peer_fp).await {
                Ok(mut tls) => {
                    let req = ControlMessage::BatchTransferRequest {
                        version: PROTOCOL_VERSION,
                        transfer_id: uuid::Uuid::new_v4(),
                        total_files: 1,
                        total_bytes: 13,
                        files: vec![ManifestEntry {
                            file_index: 0,
                            relpath: "../../adversarial_pwnd.txt".to_string(),
                            size: 13,
                            mtime: None,
                        }],
                    };
                    let _ = beside_core::protocol::frame::write_frame(&mut tls, &req.serialize()?)
                        .await;
                    let resp = beside_core::protocol::frame::read_frame(&mut tls).await;
                    match resp {
                        Ok(frame) => {
                            if let Ok(ControlMessage::TransferResponse { decision, .. }) =
                                ControlMessage::deserialize(&frame)
                            {
                                if decision == TransferDecision::Decline {
                                    println!("[PASS] Peer declined traversal path with TransferDecision::Decline.");
                                } else {
                                    println!(
                                        "[FAIL] Peer accepted traversal manifest! Decision: {:?}",
                                        decision
                                    );
                                }
                            } else {
                                println!("[PASS] Peer sent error frame for traversal manifest.");
                            }
                        }
                        Err(_) => println!("[PASS] Peer closed connection on traversal manifest."),
                    }
                }
                Err(e) => println!("[FAIL] Could not connect: {}", e),
            }

            // Attack 2: Windows Reserved Device Name
            print!("3. Testing Windows Reserved Name attack (CON.txt)... ");
            std::io::stdout().flush().ok();
            match connect_paired(&target, &cert, &peer_fp).await {
                Ok(mut tls) => {
                    let req = ControlMessage::BatchTransferRequest {
                        version: PROTOCOL_VERSION,
                        transfer_id: uuid::Uuid::new_v4(),
                        total_files: 1,
                        total_bytes: 10,
                        files: vec![ManifestEntry {
                            file_index: 0,
                            relpath: "CON.txt".to_string(),
                            size: 10,
                            mtime: None,
                        }],
                    };
                    let _ = beside_core::protocol::frame::write_frame(&mut tls, &req.serialize()?)
                        .await;
                    let resp = beside_core::protocol::frame::read_frame(&mut tls).await;
                    match resp {
                        Ok(frame) => {
                            if let Ok(ControlMessage::TransferResponse { decision, .. }) =
                                ControlMessage::deserialize(&frame)
                            {
                                if decision == TransferDecision::Decline {
                                    println!("[PASS] Peer declined reserved name with TransferDecision::Decline.");
                                } else {
                                    println!(
                                        "[FAIL] Peer accepted reserved name! Decision: {:?}",
                                        decision
                                    );
                                }
                            } else {
                                println!("[PASS] Peer sent error frame for reserved name.");
                            }
                        }
                        Err(_) => println!("[PASS] Peer closed connection on reserved name."),
                    }
                }
                Err(e) => println!("[FAIL] Could not connect: {}", e),
            }

            // Attack 3: Unicode BiDi Spoofing (RLO U+202E)
            print!("4. Testing Unicode BiDi RLO spoof attack (invoice\\u{{202E}}fdp.exe)... ");
            std::io::stdout().flush().ok();
            match connect_paired(&target, &cert, &peer_fp).await {
                Ok(mut tls) => {
                    let req = ControlMessage::BatchTransferRequest {
                        version: PROTOCOL_VERSION,
                        transfer_id: uuid::Uuid::new_v4(),
                        total_files: 1,
                        total_bytes: 20,
                        files: vec![ManifestEntry {
                            file_index: 0,
                            relpath: "invoice\u{202E}fdp.exe".to_string(),
                            size: 20,
                            mtime: None,
                        }],
                    };
                    let _ = beside_core::protocol::frame::write_frame(&mut tls, &req.serialize()?)
                        .await;
                    let resp = beside_core::protocol::frame::read_frame(&mut tls).await;
                    match resp {
                        Ok(frame) => {
                            if let Ok(ControlMessage::TransferResponse { decision, .. }) =
                                ControlMessage::deserialize(&frame)
                            {
                                if decision == TransferDecision::Decline {
                                    println!("[PASS] Peer declined BiDi spoof path with TransferDecision::Decline.");
                                } else {
                                    println!(
                                        "[FAIL] Peer accepted BiDi spoof! Decision: {:?}",
                                        decision
                                    );
                                }
                            } else {
                                println!("[PASS] Peer sent error frame for BiDi spoof.");
                            }
                        }
                        Err(_) => println!("[PASS] Peer closed connection on BiDi spoof."),
                    }
                }
                Err(e) => println!("[FAIL] Could not connect: {}", e),
            }

            // Attack 4: Unknown Fields Injection
            print!("5. Testing Unknown JSON fields rejection... ");
            std::io::stdout().flush().ok();
            match connect_paired(&target, &cert, &peer_fp).await {
                Ok(mut tls) => {
                    let bad_json = r#"{"type":"session_init","version":2,"device_name":"Attacker","instance_id":"00000000-0000-0000-0000-000000000000","malicious_injected_field":999}"#;
                    let _ =
                        beside_core::protocol::frame::write_frame(&mut tls, bad_json.as_bytes())
                            .await;
                    let resp = beside_core::protocol::frame::read_frame(&mut tls).await;
                    match resp {
                        Ok(_) => println!("[FAIL] Peer accepted unknown JSON fields!"),
                        Err(_) => {
                            println!("[PASS] Peer rejected unknown fields and closed connection.")
                        }
                    }
                }
                Err(e) => println!("[FAIL] Could not connect: {}", e),
            }

            // Attack 5: Oversized Manifest Entry (100 TB Storage Bomb)
            print!("6. Testing Oversized Entry / Storage Bomb (100 TB)... ");
            std::io::stdout().flush().ok();
            match connect_paired(&target, &cert, &peer_fp).await {
                Ok(mut tls) => {
                    let req = ControlMessage::BatchTransferRequest {
                        version: PROTOCOL_VERSION,
                        transfer_id: uuid::Uuid::new_v4(),
                        total_files: 1,
                        total_bytes: 109_951_162_777_600,
                        files: vec![ManifestEntry {
                            file_index: 0,
                            relpath: "huge_100tb.bin".to_string(),
                            size: 109_951_162_777_600,
                            mtime: None,
                        }],
                    };
                    let _ = beside_core::protocol::frame::write_frame(&mut tls, &req.serialize()?)
                        .await;
                    let resp = beside_core::protocol::frame::read_frame(&mut tls).await;
                    match resp {
                        Ok(frame) => {
                            if let Ok(ControlMessage::TransferResponse { decision, .. }) =
                                ControlMessage::deserialize(&frame)
                            {
                                if decision == TransferDecision::InsufficientStorage
                                    || decision == TransferDecision::Decline
                                {
                                    println!("[PASS] Peer declined 100 TB bomb with TransferDecision::{:?}.", decision);
                                } else {
                                    println!(
                                        "[FAIL] Peer accepted 100 TB bomb! Decision: {:?}",
                                        decision
                                    );
                                }
                            } else {
                                println!("[PASS] Peer sent error frame for 100 TB bomb.");
                            }
                        }
                        Err(_) => println!("[PASS] Peer closed connection on 100 TB storage bomb."),
                    }
                }
                Err(e) => println!("[FAIL] Could not connect: {}", e),
            }

            println!("\n================ ALL ADVERSARIAL TESTS COMPLETE ================");
        }

        Commands::GenerateVendorKeypair => {
            if !cfg!(any(test, debug_assertions, feature = "test-helpers")) {
                return Err(
                    "generate-vendor-keypair is disabled in release builds without test-helpers"
                        .into(),
                );
            }
            let (priv_hex, pub_hex, rust_arr) =
                beside_core::identity::license::generate_vendor_keypair()?;
            println!("================ BESIDE PRO VENDOR KEYPAIR ================");
            println!("KEEP PRIVATE SEED SECRET (Cloudflare Worker Secret VENDOR_PRIVATE_KEY_HEX):");
            println!("  {}", priv_hex);
            println!("\nPublic Key (64-char hex):");
            println!("  {}", pub_hex);
            println!("\nRust Constant (core/src/identity/license.rs -> VENDOR_PUBLIC_KEY_BYTES):");
            println!(
                "pub const VENDOR_PUBLIC_KEY_BYTES: [u8; 32] = {};",
                rust_arr
            );
            println!("===========================================================");
        }

        Commands::SignOfflineLicense {
            vendor_seed_hex,
            license_id,
            device_fingerprint,
            expires_at,
            out,
        } => {
            if !cfg!(any(test, debug_assertions, feature = "test-helpers")) {
                return Err(
                    "sign-offline-license is disabled in release builds without test-helpers"
                        .into(),
                );
            }
            let seed = vendor_seed_hex
                .or_else(|| std::env::var("BESIDE_VENDOR_PRIVATE_KEY_HEX").ok())
                .unwrap_or_else(|| {
                    "0000000000000000000000000000000000000000000000000000000000000000".to_string()
                });
            let issued_at = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_secs();
            let cert = beside_core::identity::license::sign_pro_license_cert(
                &seed,
                &license_id,
                &device_fingerprint,
                issued_at,
                expires_at,
            )?;
            let json = serde_json::to_string_pretty(&cert)?;
            if let Some(out_path) = out {
                if let Some(parent) = out_path.parent() {
                    if !parent.as_os_str().is_empty() {
                        std::fs::create_dir_all(parent)?;
                    }
                }
                std::fs::write(&out_path, &json)?;
                println!(
                    "Signed Beside Pro certificate written to {}",
                    out_path.display()
                );
            } else {
                println!("{}", json);
            }
        }

        Commands::GenerateAdminKeypair => {
            let (priv_hex, pub_hex, _) = beside_core::identity::license::generate_vendor_keypair()?;
            println!("Closr organisation ADMIN keypair");
            println!("  Private seed (KEEP OFFLINE, never ship to devices): {}", priv_hex);
            println!("  Public key  (install as admin_pubkey.hex on devices): {}", pub_hex);
        }

        Commands::PolicySign { policy_file, admin_seed_hex, out } => {
            let seed = admin_seed_hex
                .or_else(|| std::env::var("CLOSR_ADMIN_SEED_HEX").ok())
                .ok_or("Provide --admin-seed-hex or set CLOSR_ADMIN_SEED_HEX")?;
            let policy: beside_core::policy::TransferPolicy =
                serde_json::from_str(&std::fs::read_to_string(&policy_file)?)?;
            let signed = beside_core::policy::sign_policy(&seed, &policy)?;
            std::fs::write(&out, serde_json::to_string_pretty(&signed)?)?;
            println!("Signed policy '{}' (serial {}) -> {}", policy.org_name, policy.serial, out.display());
        }

        Commands::PolicyShow => match beside_core::policy::load_managed_policy(&cli.config_dir) {
            beside_core::policy::PolicyStatus::Unmanaged => {
                println!("Personal device: no organisation policy is enforced.");
            }
            beside_core::policy::PolicyStatus::Managed(p) => {
                println!("Managed by '{}' (policy serial {})", p.org_name, p.serial);
                println!("{}", serde_json::to_string_pretty(&p)?);
            }
            beside_core::policy::PolicyStatus::Locked(why) => {
                println!("LOCKED - incoming transfers refused: {}", why);
            }
        },

        Commands::AuditVerify { log, anchor } => {
            let path = log.unwrap_or_else(|| cli.config_dir.join("audit.jsonl"));
            let result = match anchor {
                Some(a) => {
                    let (seq, hash) = a.split_once(':').ok_or("--anchor must look like <seq>:<hash>")?;
                    beside_core::audit::verify_with_anchor(&path, seq.parse()?, hash)
                }
                None => beside_core::audit::verify(&path),
            };
            match result {
                Ok(r) => println!("OK: {} entries, head seq {}, head hash {}", r.entries, r.head_seq, r.head_hash),
                Err(t) => {
                    eprintln!("TAMPERED: {}", t);
                    std::process::exit(2);
                }
            }
        }

        Commands::AuditExport { log, out } => {
            let path = log.unwrap_or_else(|| cli.config_dir.join("audit.jsonl"));
            let csv = beside_core::audit::export_csv(&path)?;
            match out {
                Some(o) => {
                    std::fs::write(&o, csv)?;
                    println!("Exported verified audit log to {}", o.display());
                }
                None => print!("{}", csv),
            }
        }

        Commands::InboxPreview { file_name, peer } => {
            let mut cfg = beside_core::smart_inbox::SmartInboxConfig::load(&cli.config_dir);
            if !cfg.enabled {
                println!("Smart Inbox is OFF (create smart_inbox.json with {{\"enabled\":true}}). Preview with defaults:");
                cfg.enabled = true;
            }
            let dir = cfg.destination_dir(Path::new("Downloads/Closr"), &file_name, &peer, beside_core::policy::now_unix_secs());
            println!("{}", dir.join(&file_name).display());
        }

        Commands::LicenseStatus => {
            let dev_name = get_device_name(&cli.config_dir, "Beside Device");
            let dev_cert = load_or_generate_device_identity(&cli.config_dir, &dev_name)?;
            let status = beside_core::identity::license::verify_local_pro_license(&cli.config_dir);
            println!("================ BESIDE LICENSE STATUS ================");
            println!("Device Name:        {}", dev_name);
            println!("Device Fingerprint: {}", dev_cert.fingerprint);
            match status {
                beside_core::identity::license::LicenseStatus::Pro(cert) => {
                    println!("Tier:               BESIDE PRO (Verified Offline Certificate)");
                    println!("License Key ID:     {}", cert.license_id);
                    println!("Issued At (Unix):   {}", cert.issued_at);
                    println!(
                        "Expires At:         {}",
                        cert.expires_at
                            .map(|e| e.to_string())
                            .unwrap_or_else(|| "Never (Lifetime)".to_string())
                    );
                }
                beside_core::identity::license::LicenseStatus::Free => {
                    println!("Tier:               BESIDE FREE");
                    println!("Limits:             1 MB max file size | 1 file per transfer | No folders | 40 chars text | 1 trusted device | Manual receive approval");
                }
            }
            println!("=======================================================");
        }
    }

    Ok(())
}
