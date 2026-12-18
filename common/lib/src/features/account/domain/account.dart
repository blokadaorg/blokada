import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart' as acc;
import 'package:common/src/platform/account/restore/restore.dart';

part 'actor.dart';

/// Wires the actors that follow AccountStore: the legacy AccountId sync and
/// the Android restore key. Registered right after AccountStore so their
/// listeners are in place before startup loads or creates the account.
class AccountModule with Module {
  @override
  onCreateModule() async {
    await register(AccountActor());

    // Only the real Android app holds a restore key; see AccountRestoreKey.
    await register<AccountRestoreChannel>(
      Core.act.isAndroid && Core.act.isProd
          ? PlatformAccountRestoreChannel()
          : NoOpAccountRestoreChannel(),
    );
    await register(AccountRestoreKey());
  }
}
