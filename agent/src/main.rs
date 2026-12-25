#[cfg(target_os = "macos")]
mod agent;
mod relay;
#[cfg(test)]
mod tests;
mod wire;

#[cfg(target_os = "macos")]
fn main() {
    agent::run();
}
#[cfg(not(target_os = "macos"))]
fn main() {
    eprintln!("Voice Direct needs an Apple Silicon Mac. Run cargo test for local relay tests.");
    std::process::exit(1);
}
