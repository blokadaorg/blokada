import 'package:common/src/features/config/domain/config.dart';
import 'package:common/src/features/onboard/domain/onboard.dart';
import 'package:common/src/features/payment/domain/payment.dart';
import 'package:common/src/features/support/domain/support.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/platform/perm/perm.dart';
import 'package:dartx/dartx.dart';

import 'package:common/src/app_variants/family/module/family/family.dart';
import '../account/account.dart';
import '../account/refresh/refresh.dart';
import '../app/start/start.dart';
import '../stage/channel.pg.dart';
import '../stage/stage.dart';
import 'channel.act.dart';
import 'channel.pg.dart';

class CommandStore with Logging, Actor implements CommandEvents {
  final CommandOps? commandOps;

  CommandStore({this.commandOps});

  late final _stage = Core.get<StageStore>();
  late final _account = Core.get<AccountStore>();
  late final _accountRefresh = Core.get<AccountRefreshStore>();
  late final _appStart = Core.get<AppStartStore>();
  late final _permission = Core.get<PlatformPermActor>();
  late final _scheduler = Core.get<Scheduler>();

  void onRegister() {
    Core.register<CommandStore>(this);
    // Mocked builds take native commands too, so a debug restore sent at
    // launch reaches the simulator and emulator builds it exists for.
    if (Core.act.isProd || Core.act.isMocked) CommandEvents.setup(this);
  }

  Future<void> acceptCommands(Marker m) async {
    await log(m).trace("acceptCommands", (m) async {
      await (commandOps ?? getOps()).doCanAcceptCommands();
    });
  }

  final newCommands = [
    "INFO",
    "WARNING",
    "ERROR",
    "SHARELOG",
    "SUPPORTNOTIFY",
    "FAMILYLINK",
    "FAMILYLINKEXTERNAL",
    "ENABLEDECK",
    "DISABLEDECK",
    "TOGGLELISTBYTAG",
    "NOTIFICATIONTAPPED",
    "APPLENOTIFICATIONTOKEN",
    "FCMNOTIFICATIONTOKEN",
    "FCMEVENT",
    "NEWPLUS",
    "VPNSTATUS",
    commandLogLevel.toUpperCase(),
    cmdPaymentHandleSuccess.toUpperCase(),
    cmdPaymentHandleFailure.toUpperCase(),
    cmdPaymentHandleScreenClosed.toUpperCase(),
    cmdOnboard.toUpperCase(),
    cmdOnboardReset.toUpperCase(),
  ];

  @override
  Future<void> onCommand(String command, Marker m) async {
    for (var cmd in newCommands) {
      if (command.toUpperCase().startsWith(cmd)) {
        return await commands.execute(m, command, null);
      }
    }

    final cmd = _commandFromString(command);
    await log(m).trace(_cmdName(command, null), (m) async {
      return await _execute(cmd, m);
    });
  }

  @override
  Future<void> onCommandWithParam(String command, String p1, Marker m) async {
    for (var cmd in newCommands) {
      if (command.toUpperCase().startsWith(cmd)) {
        return await commands.execute(m, command, [p1]);
      }
    }

    final cmd = _commandFromString(command);
    await log(m).trace(_cmdName(command, p1), (m) async {
      return await _execute(cmd, m, p1: p1);
    });
  }

  @override
  Future<void> onCommandWithParams(String command, String p1, String p2, Marker m) async {
    for (var cmd in newCommands) {
      if (command.toUpperCase().startsWith(cmd)) {
        return await commands.execute(m, command, [p1, p2]);
      }
    }

    final cmd = _commandFromString(command);
    await log(m).trace(_cmdName(command, p1), (m) async {
      return await _execute(cmd, m, p1: p1, p2: p2);
    });
  }

  onCommandString(String command, Marker m) async {
    return await log(m).trace("onCommandString", (m) async {
      final commandParts = command.split(" ");

      for (var cmd in newCommands) {
        if (command.toUpperCase().startsWith(cmd)) {
          return await commands.execute(m, commandParts[0], commandParts.sublist(1));
        }
      }

      final cmd = _commandFromString(commandParts.first);
      final p1 = commandParts.elementAtOrNull(1);
      final p2 = commandParts.elementAtOrNull(2);
      return await _execute(cmd, m, p1: p1, p2: p2);
    });
  }

  _execute(CommandName cmd, Marker m, {String? p1, String? p2}) async {
    switch (cmd) {
      case CommandName.url:
        _ensureParam(p1);
        return await _executeUrl(p1!, m);
      case CommandName.restore:
        // Same restore as the Restore Account ID dialog, which both flavors
        // offer. Debug builds send it from the command line to set up a test
        // account on a fresh install (see the restore-account make targets).
        _ensureParam(p1);
        // No deadline: startup can retry for longer than any fixed timeout,
        // and a restore given up on would leave the startup account in place.
        await _accountRefresh.initialized;
        await _account.restore(p1!, m);
        // On a fresh install the restore's result dialog replaces the intro
        // sheet before its Continue runs; mark the intro seen as Continue
        // would, or it comes back on the next launch.
        if (!Core.act.isFamily) await Core.get<OnboardActor>().markIntroSeen(m);
        return await _accountRefresh.syncAccount(_account.account, m);
      case CommandName.account:
        return _account.account?.id;
      case CommandName.pause:
        // "local": the Android stuck tunnel prompt, which must work when the
        // network blocks the cloud API (#381).
        if (p1 == "local") return await _appStart.pauseAppLocalFirst(m);
        return await _appStart.pauseAppIndefinitely(m);
      case CommandName.unpause:
        return await _appStart.unpauseApp(m);
      case CommandName.foreground:
        return await _stage.setForeground(m);
      case CommandName.background:
        return await _stage.setBackground(m);
      case CommandName.route:
        _ensureParam(p1);
        return await _stage.setRoute(p1!, m);
      case CommandName.modalShow:
        _ensureParam(p1);
        return await _stage.showModal(_modalFromString(p1!), m);
      case CommandName.modalShown:
        _ensureParam(p1);
        return await _stage.modalShown(_modalFromString(p1!), m);
      case CommandName.modalDismiss:
        return await _stage.dismissModal(m);
      case CommandName.modalDismissed:
        return await _stage.modalDismissed(m);
      case CommandName.back:
        return await _stage.back();
      case CommandName.crashLog:
        //return await _tracer.checkForCrashLog(force: true, m);
        return;
      case CommandName.supportAskNotificationPerms:
        return await _permission.askNotificationPermissions(m);
      case CommandName.askSupport:
        // The Ask support button of a native error alert, which names its
        // modal. Normalized here, since Android sends it in upper case; a name
        // this build does not know still opens the chat, without the alert.
        _ensureParam(p1);
        final alert = _lowercaseModals[p1!.toLowerCase()]?.name;
        return await Core.get<SupportActor>().askSupport(m, SupportEvent.errorHelp, alert: alert);
      case CommandName.schedulerPing:
        await _scheduler.pingFromBackground(m);
        return;
      default:
        throw Exception("Unsupported command: $cmd");
    }
  }

  _executeUrl(String url, Marker m) async {
    try {
      if (url.startsWith(familyLinkBase)) {
        // Validated properly in LinkActor; here we only route. URL commands
        // carry links opened from outside the app, which always confirm.
        return await onCommandWithParam("FAMILYLINKEXTERNAL", url, m);
        // } else if (url.startsWith(onboardLinkBase)) {
        //   // Show onboard
        //   final screen = url.split("screen=").last.trim();
        //   if (screen.isEmpty) {
        //     throw Exception("Unknown onboard screen parameter");
        //   }
        //
        //   return await onCommandWithParam(cmdOnboard, screen, m);
      } else {
        // Any other url just should open the app, do nothing
      }
    } catch (e) {
      await _stage.showModal(StageModal.fault, m);
      rethrow;
    }
  }

  _ensureParam(String? p1) {
    if (p1 == null) throw Exception("Missing parameter");
  }

  String _cmdName(String cmd, String? p1) {
    return cmd + (p1 != null ? "(${shortString(p1, length: 16)})" : "()");
  }

  String shortString(String s, {int length = 64}) {
    if (s.length > length) {
      return "${s.substring(0, length).replaceAll("\n", "").trim()}[...]";
    } else {
      return s.replaceAll("\n", "").trim();
    }
  }

  final Map<String, CommandName> _lowercaseCommandNames = {
    for (var cmd in CommandName.values) cmd.name.toLowerCase(): cmd,
  };

  CommandName _commandFromString(String command) {
    try {
      return CommandName.values.byName(command);
    } catch (_) {
      try {
        return _lowercaseCommandNames[command.toLowerCase()]!;
      } catch (_) {
        throw ArgumentError("Unknown command: $command");
      }
    }
  }

  final Map<String, StageModal> _lowercaseModals = {
    for (var cmd in StageModal.values) cmd.name.toLowerCase(): cmd,
  };

  StageModal _modalFromString(String command) {
    try {
      return StageModal.values.byName(command);
    } catch (_) {
      try {
        return _lowercaseModals[command.toLowerCase()]!;
      } catch (_) {
        throw ArgumentError("Unknown modal: $command");
      }
    }
  }
}
