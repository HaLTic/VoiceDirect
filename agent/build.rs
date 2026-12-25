fn main() {
    println!("cargo:rerun-if-changed=src/watch.m");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    let out = std::path::PathBuf::from(std::env::var_os("OUT_DIR").unwrap()).join("watch.o");
    let status = std::process::Command::new("/usr/bin/xcrun")
        .args([
            "clang",
            "-arch",
            "arm64",
            "-fobjc-arc",
            "-fblocks",
            "-O2",
            "-Wall",
            "-c",
            "src/watch.m",
            "-o",
        ])
        .arg(&out)
        .status()
        .expect("Apple build tools required");
    assert!(status.success(), "Could not build workspace observer");
    println!("cargo:rustc-link-arg={}", out.display());
    println!("cargo:rustc-link-lib=framework=AppKit");
    println!("cargo:rustc-link-lib=framework=Foundation");
    println!("cargo:rustc-link-lib=objc");
}
