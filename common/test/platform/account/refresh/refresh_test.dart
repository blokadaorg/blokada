import 'dart:convert';

import 'package:common/src/features/notification/domain/notification.dart';
import 'package:common/src/features/api/domain/api.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/account/account.dart';
import 'package:common/src/platform/account/api.dart';
import 'package:common/src/platform/account/refresh/json.dart';
import 'package:common/src/platform/account/refresh/refresh.dart';
import 'package:common/src/platform/account/restore/restore.dart';
import 'package:common/src/platform/stage/channel.pg.dart';
import 'package:common/src/platform/stage/stage.dart';
import 'package:common/src/features/plus/domain/plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import '../../../fixtures.dart';
import '../../../tools.dart';
@GenerateNiceMocks([
  MockSpec<Scheduler>(),
  MockSpec<AccountStore>(),
  MockSpec<AccountRefreshStore>(),
  MockSpec<NotificationActor>(),
  MockSpec<StageStore>(),
  MockSpec<Persistence>(),
  MockSpec<PlusActor>(),
  MockSpec<AccountRestoreKey>(),
])
import 'refresh_test.mocks.dart';

void main() {
  group("store", () {
    test("willExpireAccountProperly", () async {
      await withTrace((m) async {
        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<AccountStore>(AccountStore());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());
        Core.register<PlusActor>(MockPlusActor());

        // Initial state
        final subject = AccountRefreshStore();
        mockAct(subject);
        expect(subject.expiration.status, AccountStatus.init);

        // Account will expire very soon
        AccountState account = AccountState(
            Fixtures.accountId,
            JsonAccount(
                id: Fixtures.accountId,
                activeUntil: DateTime.now().add(const Duration(seconds: 10)).toIso8601String(),
                type: AccountType.cloud.name,
                active: true));
        await subject.syncAccount(account, m);
        expect(subject.expiration.status, AccountStatus.expiring);

        // Account already expired
        account = AccountState(
            Fixtures.accountId,
            JsonAccount(
                id: Fixtures.accountId,
                activeUntil: DateTime.now().toIso8601String(),
                type: AccountType.libre.name,
                active: false));
        await subject.syncAccount(account, m);
        expect(subject.expiration.status, AccountStatus.expired);

        // Account reset to Inactive
        await subject.markAsInactive(m);
        expect(subject.expiration.status, AccountStatus.inactive);
      });
    });

    test("willFetchAccountOnAppStartAndTimerFired", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        when(account.load(any)).thenAnswer((_) async {
          account.account = _accountState(
            activeUntil: DateTime.now().add(const Duration(days: 3)),
            type: AccountType.plus,
            active: true,
          );
        });
        when(account.fetch(any)).thenAnswer((_) async {});
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        // Initial state
        final subject = AccountRefreshStore();
        expect(subject.expiration.status, AccountStatus.init);

        // Load and refresh account on start
        await subject.init(m);
        verify(account.load(any)).called(1);
        verify(account.fetch(any)).called(1);

        // Imagine timer fired
        await subject.onTimerFired(m);
        verify(account.fetch(any)).called(1);
      });
    });

    test("willCreateAccountIfCouldNotFetch", () async {
      await withTrace((m) async {
        final account = MockAccountStore();
        when(account.load(any)).thenThrow(Exception("No existing account"));
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        // Initial state
        final subject = AccountRefreshStore();
        expect(subject.expiration.status, AccountStatus.init);

        // Load and refresh account on start
        await subject.init(m);

        verify(account.load(any)).called(1);
        verifyNever(account.fetch(any));
        verify(account.createAccount(any)).called(1);
      });
    });

    test("initializedCompletesOnlyAfterInit", () async {
      await withTrace((m) async {
        final account = MockAccountStore();
        when(account.load(any)).thenThrow(Exception("No existing account"));
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final subject = AccountRefreshStore();
        var done = false;
        subject.initialized.then((_) => done = true);

        await Future<void>.delayed(Duration.zero);
        expect(done, false);

        await subject.init(m);
        await Future<void>.delayed(Duration.zero);
        expect(done, true);
      });
    });

    group("restoreKey", () {
      // A fresh Android install with no stored account, as on a new phone
      // that Auto Backup did not cover.
      Future<(_TestAccountStore, MockAccountRestoreKey)> freshAndroid() async {
        Core.act = ActScreenplay(ActScenario.test, Flavor.v6, PlatformType.android);
        final account = _TestAccountStore();
        when(account.load(any)).thenThrow(Exception("No existing account"));
        when(account.createAccount(any)).thenAnswer((_) async {
          account.account = _accountState(
            id: "newnewnewnew",
            activeUntil: DateTime.now(),
            type: AccountType.libre,
            active: false,
          );
        });
        Core.register<AccountStore>(account);
        final restoreKey = MockAccountRestoreKey();
        Core.register<AccountRestoreKey>(restoreKey);
        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());
        return (account, restoreKey);
      }

      test("willRestoreAccountFromKeyInsteadOfCreatingOne", () async {
        await withTrace((m) async {
          final (account, restoreKey) = await freshAndroid();
          when(restoreKey.read(any)).thenAnswer((_) async => Fixtures.accountId);
          when(account.restoreFromKey(Fixtures.accountId, any)).thenAnswer((_) async {
            account.account = _accountState(
              activeUntil: DateTime.now().add(const Duration(days: 30)),
              type: AccountType.cloud,
              active: true,
            );
          });

          final subject = AccountRefreshStore();
          await subject.init(m);

          verify(account.restoreFromKey(Fixtures.accountId, any)).called(1);
          verifyNever(account.createAccount(any));
          verifyNever(restoreKey.clear(any));
          verify(restoreKey.sync(any)).called(1);
          expect(subject.expiration.status, AccountStatus.active);
        });
      });

      test("willCreateAccountWhenThereIsNoKey", () async {
        await withTrace((m) async {
          final (account, restoreKey) = await freshAndroid();
          when(restoreKey.read(any)).thenAnswer((_) async => null);

          await AccountRefreshStore().init(m);

          verifyNever(account.restoreFromKey(any, any));
          verify(account.createAccount(any)).called(1);
        });
      });

      for (final error in [HttpCodeException(404, "gone"), InvalidAccountId()]) {
        test("willDropKeyAndCreateAccountOn${error.runtimeType}", () async {
          await withTrace((m) async {
            final (account, restoreKey) = await freshAndroid();
            when(restoreKey.read(any)).thenAnswer((_) async => Fixtures.accountId);
            when(account.restoreFromKey(any, any)).thenThrow(error);

            await AccountRefreshStore().init(m);

            verify(restoreKey.clear(any)).called(1);
            verify(account.createAccount(any)).called(1);
          });
        });
      }

      test("willNotCreateAccountWhenRestoreFailsOffline", () async {
        await withTrace((m) async {
          final (account, restoreKey) = await freshAndroid();
          when(restoreKey.read(any)).thenAnswer((_) async => Fixtures.accountId);
          when(account.restoreFromKey(any, any)).thenThrow(Exception("offline"));

          await expectLater(AccountRefreshStore().init(m), throwsException);

          // Startup retries; a new account now would replace the user's own.
          verifyNever(restoreKey.clear(any));
          verifyNever(account.createAccount(any));
        });
      });

      test("willNotReadKeyWhenAccountIsStored", () async {
        await withTrace((m) async {
          final (account, restoreKey) = await freshAndroid();
          when(account.load(any)).thenAnswer((_) async {
            account.account = _accountState(
              activeUntil: DateTime.now().add(const Duration(days: 30)),
              type: AccountType.cloud,
              active: true,
            );
          });

          await AccountRefreshStore().init(m);

          verifyNever(restoreKey.read(any));
          verify(restoreKey.sync(any)).called(1);
        });
      });
    });

    test("willClearStaleRefreshMetadataWhenCreatingNewAccount", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        when(account.load(any)).thenThrow(Exception("No existing account"));
        when(account.createAccount(any)).thenAnswer((_) async {
          account.account = _accountState(
            activeUntil: DateTime.now(),
            type: AccountType.libre,
            active: false,
          );
        });
        Core.register<AccountStore>(account);

        final stage = MockStageStore();
        final persistence = MockPersistence();
        when(persistence.load(any, "account:refresh")).thenAnswer(
          (_) async => jsonEncode({
            "previousAccountType": AccountType.plus.toSimpleString(),
            "seenExpiredDialog": false,
          }),
        );

        Core.register<StageStore>(stage);
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(persistence);
        Core.register<PlusActor>(MockPlusActor());

        final subject = AccountRefreshStore();
        await subject.init(m);

        verify(account.load(any)).called(1);
        verify(account.createAccount(any)).called(1);
        verifyNever(account.fetch(any));
        verify(persistence.delete(any, "account:refresh")).called(1);
        verifyNever(persistence.load(any, "account:refresh"));
        verifyNever(stage.showModal(StageModal.accountExpired, any));
      });
    });

    test("willCreateNewAccountWhenCachedAccountFetchReturns400", () async {
      await _expectInvalidCachedAccountCreatesFreshAccount(400);
    });

    test("willCreateNewAccountWhenCachedAccountFetchReturns404", () async {
      await _expectInvalidCachedAccountCreatesFreshAccount(404);
    });

    test("willReusePreloadedCachedAccountIfRefreshFails", () async {
      await withTrace((m) async {
        final account = MockAccountStore();
        final cachedAccount = AccountState(
          Fixtures.accountId,
          JsonAccount(
            id: Fixtures.accountId,
            activeUntil: DateTime.now().add(const Duration(days: 3)).toIso8601String(),
            type: AccountType.plus.name,
            active: true,
          ),
        );
        when(account.account).thenReturn(cachedAccount);
        when(account.fetch(any)).thenThrow(Exception("offline"));
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final subject = AccountRefreshStore();
        await subject.init(m);

        verifyNever(account.load(any));
        verify(account.fetch(any)).called(1);
        verifyNever(account.createAccount(any));
        expect(subject.expiration.status, AccountStatus.active);
      });
    });

    test("willKeepCachedAccountWhenFetchReturns500", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        account.account = _accountState(
          activeUntil: DateTime.now().add(const Duration(days: 3)),
          type: AccountType.plus,
          active: true,
        );
        when(account.fetch(any)).thenThrow(HttpCodeException(500, "server"));
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final subject = AccountRefreshStore();
        await subject.init(m);

        verifyNever(account.load(any));
        verify(account.fetch(any)).called(1);
        verifyNever(account.createAccount(any));
        expect(account.account?.id, Fixtures.accountId);
        expect(subject.expiration.status, AccountStatus.active);
      });
    });

    test("willKeepPersistedCachedAccountIfRefreshFails", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        when(account.load(any)).thenAnswer((_) async {
          account.account = _accountState(
            activeUntil: DateTime.now().add(const Duration(days: 3)),
            type: AccountType.plus,
            active: true,
          );
        });
        when(account.fetch(any)).thenThrow(Exception("offline"));
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final subject = AccountRefreshStore();
        await subject.init(m);

        verify(account.load(any)).called(1);
        verify(account.fetch(any)).called(1);
        verifyNever(account.createAccount(any));
        expect(account.account?.id, Fixtures.accountId);
        expect(subject.expiration.status, AccountStatus.active);
      });
    });

    test("willKeepLoadedAccountIfLoadThrowsAfterPopulatingState", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        when(account.load(any)).thenAnswer((_) async {
          account.account = _accountState(
            activeUntil: DateTime.now().add(const Duration(days: 3)),
            type: AccountType.plus,
            active: true,
          );
          throw Exception("device refresh failed");
        });
        when(account.fetch(any)).thenAnswer((_) async {});
        Core.register<AccountStore>(account);

        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final subject = AccountRefreshStore();
        await subject.init(m);

        verify(account.load(any)).called(1);
        verify(account.fetch(any)).called(1);
        verifyNever(account.createAccount(any));
        expect(account.account?.id, Fixtures.accountId);
        expect(subject.expiration.status, AccountStatus.active);
      });
    });

    test("maybeRefreshWillRespectLastRefreshTime", () async {
      await withTrace((m) async {
        Core.register<Scheduler>(MockScheduler());
        Core.register<NotificationActor>(MockNotificationActor());
        Core.register<Persistence>(MockPersistence());

        final route = StageRouteState.init().newTab(StageTab.home);
        final stage = MockStageStore();
        when(stage.route).thenReturn(route);
        Core.register<StageStore>(stage);

        final account = _TestAccountStore();
        when(account.load(any)).thenAnswer((_) async {
          account.account = _accountState(
            activeUntil: DateTime.now().add(const Duration(days: 3)),
            type: AccountType.plus,
            active: true,
          );
        });
        when(account.fetch(any)).thenAnswer((_) async {});
        Core.register<AccountStore>(account);

        // Initial state
        final subject = AccountRefreshStore();
        expect(subject.expiration.status, AccountStatus.init);

        // Load and refresh account on start
        await subject.init(m);
        verify(account.fetch(any)).called(1);

        // Set last refresh as it never refreshed
        subject.lastRefresh = DateTime(0);

        await subject.onRouteChanged(route, m);
        verify(account.fetch(any)).called(1);
      });
    });

    test("onAccountExpiryEvent keeps scheduled delivery for future expiry", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        final futureExpiry = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().toUtc().millisecondsSinceEpoch + const Duration(hours: 6).inMilliseconds,
          isUtc: true,
        );
        account.account = _accountState(
          activeUntil: futureExpiry,
          type: AccountType.cloud,
          active: true,
        );
        when(account.fetch(any)).thenAnswer((_) async {});
        Core.register<AccountStore>(account);

        final notification = MockNotificationActor();
        Core.register<NotificationActor>(notification);
        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<Persistence>(MockPersistence());
        Core.register<PlusActor>(MockPlusActor());

        final subject = AccountRefreshStore();
        await subject.onAccountExpiryEvent(m);

        final captured = verify(notification.show(
          NotificationId.accountExpired,
          any,
          when: captureAnyNamed('when'),
        )).captured;
        expect(captured, hasLength(1));

        final scheduledAt = captured.first as DateTime;
        expect(scheduledAt.toUtc(), futureExpiry.toUtc());
      });
    });

    test("onAccountExpiryEvent delivers immediate notification when already expired", () async {
      await withTrace((m) async {
        final account = _TestAccountStore();
        final expiredAt = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().toUtc().millisecondsSinceEpoch - const Duration(hours: 1).inMilliseconds,
          isUtc: true,
        );
        account.account = _accountState(
          activeUntil: expiredAt,
          type: AccountType.libre,
          active: false,
        );
        when(account.fetch(any)).thenAnswer((_) async {});
        Core.register<AccountStore>(account);

        final notification = MockNotificationActor();
        Core.register<NotificationActor>(notification);
        Core.register<StageStore>(MockStageStore());
        Core.register<Scheduler>(MockScheduler());
        Core.register<Persistence>(MockPersistence());
        Core.register<PlusActor>(MockPlusActor());

        final subject = AccountRefreshStore();
        await subject.onAccountExpiryEvent(m);

        verify(notification.show(NotificationId.accountExpired, any)).called(1);
        verifyNever(notification.show(
          NotificationId.accountExpired,
          any,
          when: anyNamed('when'),
        ));
      });
    });

    // The reported bug: repeat dispatches for one lapse, all carrying the same
    // active_until, each showing the notification again.
    test("onAccountExpiryEvent notifies once for repeated events", () async {
      await withTrace((m) async {
        final subject = _expirySubject(expiredAt: _agoUtc(const Duration(hours: 1)));

        await subject.store.onAccountExpiryEvent(m);
        await subject.store.onAccountExpiryEvent(m);

        verify(subject.notification.show(NotificationId.accountExpired, any)).called(1);
      });
    });

    // The mark is the expiry, not the string carrying it.
    test("onAccountExpiryEvent matches a stored expiry written in another offset", () async {
      await withTrace((m) async {
        final expiry = _agoUtc(const Duration(hours: 1));
        // The same instant, expressed as +02:00 instead of Z.
        final shifted = expiry.add(const Duration(hours: 2)).toIso8601String();
        final sameInstant = "${shifted.replaceFirst("Z", "")}+02:00";

        final subject = _expirySubject(
          expiredAt: expiry,
          metadata: {"expiryNotifiedFor": sameInstant},
        );

        await subject.store.onAccountExpiryEvent(m);

        verifyNever(subject.notification.show(NotificationId.accountExpired, any));
      });
    });

    test("onAccountExpiryEvent notifies again after a renewal and a later expiry", () async {
      await withTrace((m) async {
        final subject = _expirySubject(expiredAt: _agoUtc(const Duration(hours: 1)));

        await subject.store.onAccountExpiryEvent(m);

        // Renewed: a future expiry is scheduled, which ends the lapse.
        subject.account.account = _accountState(
          activeUntil: DateTime.now().toUtc().add(const Duration(days: 30)),
          type: AccountType.plus,
          active: true,
        );
        await subject.store.onAccountExpiryEvent(m);

        // Lapsed again.
        subject.account.account = _accountState(
          activeUntil: _agoUtc(const Duration(minutes: 1)),
          type: AccountType.libre,
          active: false,
        );
        await subject.store.onAccountExpiryEvent(m);

        verify(subject.notification.show(NotificationId.accountExpired, any)).called(2);
      });
    });

    test("onAccountExpiryEvent does not notify when active_until is missing", () async {
      await withTrace((m) async {
        final subject = _expirySubject(expiredAt: _agoUtc(const Duration(hours: 1)));
        subject.account.account = AccountState(
          Fixtures.accountId,
          JsonAccount(
            id: Fixtures.accountId,
            activeUntil: null,
            type: AccountType.libre.name,
            active: false,
          ),
        );

        await subject.store.onAccountExpiryEvent(m);

        verifyNever(subject.notification.show(NotificationId.accountExpired, any));
      });
    });

    // Nothing serializes the FCM handler, so a burst must not slip two
    // notifications past the check while the first is still in flight.
    test("onAccountExpiryEvent notifies once for events that overlap", () async {
      await withTrace((m) async {
        final subject = _expirySubject(expiredAt: _agoUtc(const Duration(hours: 1)));

        await Future.wait([
          subject.store.onAccountExpiryEvent(m),
          subject.store.onAccountExpiryEvent(m),
        ]);

        verify(subject.notification.show(NotificationId.accountExpired, any)).called(1);
      });
    });

    // The mark must not survive a notification that was never shown, or the
    // lapse is silenced for good.
    test("onAccountExpiryEvent retries after the notification failed to show", () async {
      await withTrace((m) async {
        final subject = _expirySubject(expiredAt: _agoUtc(const Duration(hours: 1)));
        when(subject.notification.show(NotificationId.accountExpired, any))
            .thenAnswer((_) async => throw Exception("no permission"));

        await expectLater(subject.store.onAccountExpiryEvent(m), throwsA(isA<Exception>()));

        when(subject.notification.show(NotificationId.accountExpired, any))
            .thenAnswer((_) async {});
        await subject.store.onAccountExpiryEvent(m);

        verify(subject.notification.show(NotificationId.accountExpired, any)).called(2);
      });
    });

    test("onAccountExpiryEvent survives corrupt stored metadata", () async {
      await withTrace((m) async {
        final subject = _expirySubject(
          expiredAt: _agoUtc(const Duration(hours: 1)),
          rawMetadata: "{not json",
        );

        await subject.store.onAccountExpiryEvent(m);

        verify(subject.account.fetch(any)).called(1);
        verify(subject.notification.show(NotificationId.accountExpired, any)).called(1);
      });
    });

    // Scheduling used to be unawaited, so a failure was dropped on the floor.
    // It is now visible, and must still not take syncAccount down with it.
    test("syncAccount survives a scheduled notification that could not be armed", () async {
      await withTrace((m) async {
        final expiry = DateTime.now().toUtc().add(const Duration(days: 3));
        final subject = _expirySubject(expiredAt: expiry, type: AccountType.plus, active: true);
        when(subject.notification.show(any, any, when: anyNamed('when')))
            .thenAnswer((_) async => throw Exception("no permission"));

        await subject.store.syncAccount(subject.account.account, m);

        expect(subject.store.expiration.status, AccountStatus.active);
      });
    });
  });

  group("JsonAccRefreshMeta", () {
    test("round trips the expiry guard field", () {
      final meta = JsonAccRefreshMeta(
        previousAccountType: AccountType.plus,
        seenExpiredDialog: true,
        expiryNotifiedFor: "2026-02-23T11:30:00.000Z",
      );

      final decoded = JsonAccRefreshMeta.fromJson(jsonDecode(jsonEncode(meta.toJson())));

      expect(decoded.previousAccountType, AccountType.plus);
      expect(decoded.seenExpiredDialog, true);
      expect(decoded.expiryNotifiedFor, "2026-02-23T11:30:00.000Z");
    });

    test("reads metadata that predates the expiry guard field", () {
      final decoded = JsonAccRefreshMeta.fromJson({
        "previousAccountType": AccountType.plus.toSimpleString(),
        "seenExpiredDialog": true,
      });

      expect(decoded.expiryNotifiedFor, isNull);
    });

    test("treats a non-string stored timestamp as absent", () {
      final decoded = JsonAccRefreshMeta.fromJson({"expiryNotifiedFor": 42});

      expect(decoded.expiryNotifiedFor, isNull);
    });
  });
}

AccountState _accountState({
  String id = Fixtures.accountId,
  required DateTime activeUntil,
  required AccountType type,
  required bool active,
}) {
  return AccountState(
    id,
    JsonAccount(
      id: id,
      activeUntil: activeUntil.toIso8601String(),
      type: type.name,
      active: active,
    ),
  );
}

Future<void> _expectInvalidCachedAccountCreatesFreshAccount(int code) async {
  await withTrace((m) async {
    const oldAccountId = "oldaccountaa";
    const newAccountId = "freshaccount";
    final account = _TestAccountStore();
    account.account = _accountState(
      id: oldAccountId,
      activeUntil: DateTime.now().add(const Duration(days: 3)),
      type: AccountType.plus,
      active: true,
    );
    when(account.fetch(any)).thenThrow(HttpCodeException(code, "invalid account"));
    when(account.createAccount(any)).thenAnswer((_) async {
      account.account = _accountState(
        id: newAccountId,
        activeUntil: DateTime.now(),
        type: AccountType.libre,
        active: false,
      );
    });
    Core.register<AccountStore>(account);

    final stage = MockStageStore();
    final persistence = MockPersistence();
    final securePersistence = MockPersistence();
    when(persistence.load(any, "account:refresh")).thenAnswer(
      (_) async => jsonEncode({
        "previousAccountType": AccountType.plus.toSimpleString(),
        "seenExpiredDialog": false,
      }),
    );

    Core.register<StageStore>(stage);
    Core.register<Scheduler>(MockScheduler());
    Core.register<NotificationActor>(MockNotificationActor());
    Core.register<Persistence>(persistence);
    Core.register<Persistence>(securePersistence, tag: Persistence.secure);
    Core.register<PlusActor>(MockPlusActor());

    final subject = AccountRefreshStore();
    await subject.init(m);

    verifyNever(account.load(any));
    verify(account.fetch(any)).called(1);
    verify(account.createAccount(any)).called(1);
    verify(securePersistence.delete(any, "account:jsonAccount", isBackup: true)).called(1);
    verify(persistence.delete(any, "account:refresh")).called(1);
    verifyNever(persistence.load(any, "account:refresh"));
    verifyNever(stage.showModal(StageModal.accountExpired, any));
    expect(account.account?.id, newAccountId);
    expect(account.account?.type, AccountType.libre);
  });
}

DateTime _agoUtc(Duration ago) => DateTime.now().toUtc().subtract(ago);

class _ExpirySubject {
  final AccountRefreshStore store;
  final _TestAccountStore account;
  final MockNotificationActor notification;

  _ExpirySubject(this.store, this.account, this.notification);
}

// A store wired for the expiry-notification paths, with persistence that
// answers with the given stored metadata.
_ExpirySubject _expirySubject({
  required DateTime expiredAt,
  AccountType type = AccountType.libre,
  bool active = false,
  Map<String, dynamic>? metadata,
  String? rawMetadata,
}) {
  final account = _TestAccountStore();
  account.account = _accountState(activeUntil: expiredAt, type: type, active: active);
  when(account.fetch(any)).thenAnswer((_) async {});
  Core.register<AccountStore>(account);

  final notification = MockNotificationActor();
  final persistence = MockPersistence();
  when(
    persistence.load(any, "account:refresh"),
  ).thenAnswer(
    (_) async => rawMetadata ?? (metadata == null ? null : jsonEncode(metadata)),
  );
  Core.register<NotificationActor>(notification);
  Core.register<Persistence>(persistence);
  Core.register<StageStore>(MockStageStore());
  Core.register<Scheduler>(MockScheduler());
  Core.register<PlusActor>(MockPlusActor());

  return _ExpirySubject(AccountRefreshStore(), account, notification);
}

class _TestAccountStore extends MockAccountStore {
  AccountState? _account;

  @override
  AccountState? get account => _account;

  @override
  set account(AccountState? value) {
    _account = value;
  }
}
