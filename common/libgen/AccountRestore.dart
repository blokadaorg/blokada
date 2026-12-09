import 'package:pigeon/pigeon.dart';

/// Android Restore Credentials, so a signed-in account comes back on a new
/// device even when Auto Backup is off or did not run. The account ID is the
/// credential itself, so the key only carries it; there is no server side.
///
/// Implemented on Android only. iOS does not compile this channel, and the
/// Dart side never calls it there.
@HostApi()
abstract class AccountRestoreOps {
  /// The account ID held by the restore key, or null when there is none or
  /// the platform cannot read it (no Play services, too old a version).
  @async
  String? doGetRestoreKey();

  /// Makes the restore key hold [accountId], replacing a key for another
  /// account. Does nothing when this device already created one for it.
  @async
  void doSetRestoreKey(String accountId);

  /// Removes the restore key, so a replaced account is not restored on the
  /// next new device.
  @async
  void doClearRestoreKey();
}
