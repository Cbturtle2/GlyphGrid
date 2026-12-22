fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    println!("cargo:rerun-if-changed=platform/open_document.m");
    println!("cargo:rustc-link-lib=framework=AppKit");
    cc::Build::new()
        .file("platform/open_document.m")
        .flag("-fobjc-arc")
        .flag("-mmacosx-version-min=13.0")
        .compile("glyphgrid_document_events");
}
