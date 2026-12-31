part of 'payment.dart';

// Emitted when user successfully finishes the payment flow
// True if the payment was restore flow (could be non-user triggered)
final paymentSuccessful = EmitterEvent<bool>("paymentSuccessful");

// Emitted when the paywall is closed
// Argument is "isError" - true if the paywall was closed due to an error
final paymentClosed = EmitterEvent<bool>("paymentClosed");

enum Placement {
  // Blokada 6 placements are Flow Builder flows. A placement's type is fixed
  // in Adapty, so moving to flows meant new ids; older app versions keep
  // reading the old paywall placements. Family is a separate Adapty app with
  // a single flow placement, which every entry point opens.
  primary("paywall_primary"),
  essentialsOnboarding("paywall_essentials_onboarding"),
  freemiumHome("paywall_freemium_home"),
  freemiumStats("paywall_freemium_stats"),
  freemiumActivity("paywall_freemium_activity"),
  freemiumFilters("paywall_freemium_filters"),
  freemiumWeekly("paywall_freemium_weekly"),
  plusUpgrade("paywall_plus"),
  // Tapping the "subscription expired" notification.
  expired("paywall_expired"),
  // Reserved for a delayed win-back push with a discount; not opened yet.
  winback("paywall_winback");

  static const _family = "paywall_primary";

  final String _id;

  const Placement(this._id);

  // The flavor is read only for placements that differ per app.
  String get id => _id != _family && Core.act.isFamily ? _family : _id;
}

class PaymentActor with Actor, Logging, ValueEmitter<bool> {
  late final _accountEphemeral = Core.get<api.AccountEphemeral>();
  late final _account = Core.get<AccountStore>();
  late final _api = Core.get<PaymentApi>();
  late final _stage = Core.get<StageStore>();
  late final _channel = Core.get<PaymentChannel>();
  late final _key = Core.get<AdaptyApiKey>();

  bool _adaptyInitialized = false;

  /// The start could not initialise Adapty, so opening the paywall has to.
  bool _initMissed = false;

  /// Adapty must not be activated twice, and a paywall opened just when the
  /// account arrives asks for the second time.
  Future<void>? _initializing;
  Completer? _preloadCompleter = Completer();
  bool _isOpened = false;
  bool _isError = false; // To prevent adapty error spam loop

  @override
  onCreate(Marker m) async {
    willAcceptOnValue(paymentSuccessful, [paymentClosed]);
  }

  @override
  onStart(Marker m) async {
    if (Core.act.isFamily) return await _init(m);

    // Without a network the first start ever has no account, and Adapty may
    // refuse. Neither may stop the start of everything that comes after this.
    if (_accountEphemeral.present == null) {
      log(m).w("Adapty: no account yet, initialising once there is one");
      _missInit();
      unawaited(_accountEphemeral.now().then((_) => _initOrMiss(m)));
      return;
    }
    await _initOrMiss(m);
  }

  Future<void> _initOrMiss(Marker m) =>
      _initializing ??= _tryInit(m).whenComplete(() => _initializing = null);

  Future<void> _tryInit(Marker m) async {
    try {
      await _init(m);
      _initMissed = false;
    } catch (e, s) {
      log(m).e(msg: "Adapty: failed initialising", err: e, stack: s);
      _missInit();
    }
  }

  /// Also lets a waiting [openPaymentScreen] go on.
  void _missInit() {
    _adaptyInitialized = false;
    _initMissed = true;
    _preloadCompleter?.complete();
    _preloadCompleter = null;
  }

  Future<void> _init(Marker m) async {
    /// Wait once account is available because we need to do the init as a part
    /// of the startup sequence (meaning we have to block in this call).
    /// We want to make sure the sub restore was tried before user continues.
    final account = await _accountEphemeral.fetch(m);

    /// The Adapty init handling is convoluted because of how they handle profiles.
    /// We do not want to create unnecessary profiles.
    ///
    /// Init flow:
    /// - if existing account id from cloud storage has ever been active, use it
    /// - if account was never active (ie. new user), init without any account ID
    if (account.hasBeenActiveBefore()) {
      // Initialise Adapty with account ID, if account has been active before
      log(m).log(
        msg: "Adapty: initialising",
        attr: {"accountId": account.id},
        sensitive: true,
      );
      _adaptyInitialized = true;
      await _channel.init(m, _key.get(), account.id, !Core.act.isRelease);
      await _syncCustomAttributes(m, account);
    } else {
      // Initialise Adapty with no account ID provided (never active)
      log(m).log(msg: "Adapty: initialising without accountId");
      _adaptyInitialized = true;
      await _channel.init(m, _key.get(), account.id, !Core.act.isRelease);
      await _syncCustomAttributes(m, account);
    }

    /// After init:
    /// - pass account id to Adapty if it changes, and has been active before
    _accountEphemeral.onChangeInstant((it) async {
      if (it.now.hasBeenActiveBefore()) {
        if (_adaptyInitialized) {
          // Pass account ID to Adapty on change, whenever active
          log(it.m).log(
            msg: "Adapty: identifying",
            attr: {"accountId": it.now.id},
            sensitive: true,
          );
          await _channel.identify(it.now.id);
          await _syncCustomAttributes(it.m, it.now);
        }
      }
    });

    // Do the preload once on start, and await as a part of the startup sequence
    await _maybePreload(m, account);
  }

  // Basic preload to avoid lag when tapping CTA
  // Only if Adapty is initialised and account is inactive
  // No expiration check, we assume user will open the paywall soon
  // And that adapty is ok with preloading
  _maybePreload(Marker m, AccountState account) async {
    if (_adaptyInitialized && !account.type.isActive()) {
      _preloadCompleter ??= Completer();
      try {
        await _channel.preload(m, Placement.primary);
        log(m).i("Adapty: preloaded paywall");
      } catch (e, s) {
        log(m).e(msg: "Adapty: failed preloading", err: e, stack: s);
      }
    }

    // No matter what we mark it as done
    _preloadCompleter?.complete();
    _preloadCompleter = null;
  }

  openPaymentScreen(Marker m, {Placement placement = Placement.primary}) async {
    return await log(m).trace("openPaymentScreen", (m) async {
      if (_isOpened) return;
      _isOpened = true;
      _isError = false;
      await _preloadCompleter?.future;
      try {
        if (_initMissed) {
          if (_accountEphemeral.present == null) throw Exception("No account yet");
          await _initOrMiss(m);
          if (_initMissed) throw Exception("Adapty is not initialised");
        }
        await _channel.showPaymentScreen(m, placement, forceReload: false);
      } catch (e, s) {
        await handleScreenClosed(m, isError: true);
        await handleFailure(m, "Failed creating paywall", e, s: s, temporary: true);
      }
    });
  }

  closePaymentScreen(Marker m, {required bool isError}) async {
    return await log(m).trace("closePaymentScreen", (m) async {
      await _channel.closePaymentScreen(isError);
      await handleScreenClosed(m, isError: isError);
    });
  }

  /// [reportAlways] is for callers outside the paywall (Settings restore),
  /// whose failure must show even after an earlier paywall error; see
  /// [handleFailure].
  checkoutSuccessfulPayment(String profileId,
      {bool restore = false, bool reportAlways = false}) async {
    await log(Markers.ui).trace("checkoutSuccessfulPayment", (m) async {
      try {
        final account = await _api.postCheckout(m, profileId);

        final type = AccountType.values.byName(account.type ?? "unknown");
        await _account.propose(account, m);
        if (!type.isActive()) throw Exception("Account inactive after restore");

        log(m).log(
          msg: "purchased/restored active account",
          attr: {"accountId": account.id},
          sensitive: true,
        );

        await emitValue(paymentSuccessful, restore, m);
      } catch (e, s) {
        await handleFailure(m, "Failed checkout", e,
            s: s, restore: restore, reportAlways: reportAlways);
      }
    });
  }

  /// Shows one failure sheet per paywall open: [_isError] holds until the
  /// paywall opens again, so an Adapty error loop does not stack sheets.
  /// [reportAlways] bypasses that for callers outside the paywall, which
  /// would otherwise stay silent after any earlier paywall error.
  handleFailure(Marker m, String msg, Object e,
      {StackTrace? s,
      bool restore = false,
      bool temporary = false,
      bool reportAlways = false}) async {
    log(m).e(msg: "Adapty: $msg", err: e, stack: s);

    if (_isError && !reportAlways) return;
    _isError = true;

    var sheet = StageModal.paymentFailed;
    if (restore) {
      sheet = StageModal.accountRestoreFailed;
    } else if (temporary) {
      sheet = StageModal.paymentTempUnavailable;
    }

    await sleepAsync(const Duration(seconds: 1));
    await _stage.showModal(sheet, m);
  }

  handleScreenClosed(Marker m, {required bool isError}) async {
    if (!_isOpened) return;
    log(m).i("Payment screen closed");
    _isOpened = false;
    await emitValue(paymentClosed, isError, m);
  }

  _syncCustomAttributes(Marker m, AccountState account) async {
    final attributes = account.jsonAccount.attributes;
    if (attributes == null || attributes.isEmpty) {
      return; // No attributes to sync
    }

    try {
      // Process attributes using Flutter converter
      final processedAttributes = AdaptyAttributeConverter.convertToCustomAttributes(attributes);

      if (processedAttributes.isEmpty) {
        log(m).i("No valid attributes to sync after processing");
        return;
      }

      // Pass processed attributes to platform channel
      await _channel.setCustomAttributes(m, {'custom_attributes': processedAttributes});
      log(m).i("Synced custom attributes to Adapty");
    } catch (e, s) {
      log(m).e(msg: "Failed syncing custom attributes", err: e, stack: s);
      // Don't fail the initialization for this
    }
  }
}
