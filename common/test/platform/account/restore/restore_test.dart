import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/account/restore/restore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../../tools.dart';
@GenerateNiceMocks([
  MockSpec<AccountStore>(),
  MockSpec<AccountRestoreChannel>(),
])
import 'restore_test.mocks.dart';

AccountState _account(String id, AccountType type) {
  return AccountState(
    id,
    JsonAccount(id: id, activeUntil: null, active: type.isActive(), type: type.name),
  );
}

void main() {
  group("restoreKey", () {
    late MockAccountStore store;
    late MockAccountRestoreChannel channel;
    late AccountRestoreKey subject;

    Future<void> setUpSubject() async {
      store = MockAccountStore();
      channel = MockAccountRestoreChannel();
      Core.register<AccountStore>(store);
      Core.register<AccountRestoreChannel>(channel);
      subject = AccountRestoreKey();
    }

    // Writes run in the background; let them finish.
    Future<void> settle() => subject.clear(Markers.testing).then((_) => clearInteractions(channel));

    test("willWriteKeyForActiveAccount", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(store.account).thenReturn(_account("abcdefabcdef", AccountType.cloud));

        await subject.onAccountChanged(m);
        await Future<void>.delayed(Duration.zero);

        verify(channel.doSetRestoreKey("abcdefabcdef")).called(1);
      });
    });

    test("willNotWriteKeyForInactiveAccount", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(store.account).thenReturn(_account("abcdefabcdef", AccountType.libre));

        await subject.onAccountChanged(m);
        await settle();

        verifyNever(channel.doSetRestoreKey(any));
      });
    });

    test("willClearKeyWhenReplacedByInactiveAccount", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(store.account).thenReturn(_account("abcdefabcdef", AccountType.libre));

        await subject.onAccountIdChanged(m);
        await Future<void>.delayed(Duration.zero);

        verify(channel.doClearRestoreKey()).called(1);
      });
    });

    test("willKeepKeyWhenReplacedByActiveAccount", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(store.account).thenReturn(_account("abcdefabcdef", AccountType.plus));

        await subject.onAccountIdChanged(m);
        await Future<void>.delayed(Duration.zero);

        // The accountChanged write replaces it instead.
        verifyNever(channel.doClearRestoreKey());
      });
    });

    test("willNotFailAccountFlowsWhenPlatformFails", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(store.account).thenReturn(_account("abcdefabcdef", AccountType.cloud));
        when(channel.doSetRestoreKey(any)).thenThrow(Exception("no play services"));

        await subject.onAccountChanged(m);
        await subject.onAccountChanged(m);
        await Future<void>.delayed(Duration.zero);

        // A failed write does not stop the queue.
        verify(channel.doSetRestoreKey(any)).called(2);
      });
    });

    test("readWillReturnSanitizedAccountId", () async {
      await withTrace((m) async {
        await setUpSubject();
        when(channel.doGetRestoreKey()).thenAnswer((_) async => " ABCDEFabcdef ");

        expect(await subject.read(m), "abcdefabcdef");
      });
    });

    test("readWillIgnoreMissingOrForeignKey", () async {
      await withTrace((m) async {
        await setUpSubject();

        when(channel.doGetRestoreKey()).thenAnswer((_) async => null);
        expect(await subject.read(m), null);

        when(channel.doGetRestoreKey()).thenAnswer((_) async => "not-an-account");
        expect(await subject.read(m), null);

        when(channel.doGetRestoreKey()).thenThrow(Exception("no play services"));
        expect(await subject.read(m), null);
      });
    });
  });
}
