#[flutter_rust_bridge::frb(sync)] // Synchronous mode for simplicity of the demo
pub fn greet(name: String) -> String {
    format!("Rust core v{} ready for {name}", protocol_version())
}

#[flutter_rust_bridge::frb(sync)]
pub fn protocol_version() -> u16 {
    zynko_proto::PROTOCOL_VERSION
}

#[flutter_rust_bridge::frb(sync)]
pub fn configure_storage_root(path: String) -> Result<(), String> {
    super::token_store::configure_storage_root(path)
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    // Default utilities - feel free to customize
    flutter_rust_bridge::setup_default_user_utils();
}
