/// Reloading the page, for the engine failure screen. Only the web has a
/// page to reload; native builds never show that screen.
library;

export 'reload_page_web.dart'
    if (dart.library.ffi) 'reload_page_native.dart'
    show reloadPage;
