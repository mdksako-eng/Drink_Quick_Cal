// services/os_notifications/os_notifications_factory.dart
// Platform-correct OS notifications: flutter_local_notifications on the native
// platforms that implement it (Android/iOS/macOS/Linux), a no-op stub on web and
// on Windows — where the plugin has no implementation and the in-app centre is
// the only channel. Conditional export is resolved at compile time; the Windows
// skip is a runtime check inside os_notifications_io.dart.

export 'os_notifications_stub.dart'
    if (dart.library.io) 'os_notifications_io.dart';