#[cfg(target_os = "macos")]
mod mac {
    use crate::State;
    use std::{
        ffi::{CStr, OsStr, c_char},
        os::unix::ffi::OsStrExt,
        path::PathBuf,
        sync::OnceLock,
    };

    static OPEN_DOCUMENT: OnceLock<rune::AppHandle<State>> = OnceLock::new();

    unsafe extern "C" {
        fn glyphgrid_link_document_adapter();
    }

    pub fn install(handle: rune::AppHandle<State>) {
        if OPEN_DOCUMENT.set(handle).is_ok() {
            // The App installs this on the main thread before launching the window.
            unsafe {
                glyphgrid_link_document_adapter();
            }
        }
    }

    #[unsafe(no_mangle)]
    extern "C" fn glyphgrid_open_document(path: *const c_char) {
        if path.is_null() {
            return;
        }
        // The Foundation URL guarantees a C string valid for the duration of this call.
        let path = unsafe { CStr::from_ptr(path) };
        let path = PathBuf::from(OsStr::from_bytes(path.to_bytes()));
        if let Some(handle) = OPEN_DOCUMENT.get() {
            handle.update(move |state, _| state.add_document(Some(&path), None));
        }
    }
}
pub fn install(handle: rune::AppHandle<crate::State>) {
    #[cfg(target_os = "macos")]
    mac::install(handle);
    #[cfg(not(target_os = "macos"))]
    let _ = handle;
}
