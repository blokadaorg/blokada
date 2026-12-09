import 'package:common/src/shared/ui/blokada_segmented_control.dart';
import 'dart:io' as io;

import 'package:common/src/features/toast/domain/toast.dart';
import 'package:common/src/features/customlist/domain/customlist.dart';
import 'package:common/src/shared/automation/ids.dart';
import 'package:common/src/features/journal/domain/journal.dart';
import 'package:common/src/features/activity/ui/activity_rule_dialog.dart';
import 'package:common/src/features/support/ui/support_dialog.dart';
import 'package:common/src/shared/ui/theme.dart';
import 'package:common/src/core/core.dart';
import 'package:common/src/app_variants/family/module/device_v3/device.dart';
import 'package:common/src/app_variants/family/module/profile/profile.dart';
import 'package:common/src/app_variants/family/widget/profile/profile_dialog.dart';
import 'package:common/src/features/plus/ui/pause_dialog.dart';
import 'package:common/src/platform/command/channel.pg.dart';
import 'package:common/src/platform/command/command.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void showSupportDialog(BuildContext context) {
  showDefaultDialog(context,
      title: Text("universal action more".i18n),
      content: (context) => const SupportDialog(),
      actions: (context) => []);
}

void showActivityRuleDialog(BuildContext context,
    {required String domainName,
    required UiJournalAction action,
    required CustomlistActor customlistActor,
    Function(ActivityRuleOption)? onSelected}) {
  ActivityRuleOption? selectedOption;

  showDefaultDialog(
    context,
    title: Text("dialog title activity rule".i18n.withParams(domainName)),
    content: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 32),
        ActivityRuleDialog(
          domainName: domainName,
          action: action,
          customlistActor: customlistActor,
          onSelected: (option) {
            selectedOption = option;
          },
        ),
      ],
    ),
    actions: (context) => [
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action cancel".i18n),
      ),
      TextButton(
        onPressed: () {
          // Close dialog immediately
          Navigator.of(context).pop();

          // Apply rule in background (fire-and-forget)
          if (selectedOption != null) {
            _applyRuleOption(
              domainName: domainName,
              action: action,
              customlistActor: customlistActor,
              option: selectedOption!,
            );
            if (onSelected != null) {
              onSelected(selectedOption!);
            }
          }
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action save".i18n),
      ),
    ],
  );
}

Future<void> _applyRuleOption({
  required String domainName,
  required UiJournalAction action,
  required CustomlistActor customlistActor,
  required ActivityRuleOption option,
}) async {
  final m = Markers.userTap;

  // Determine which list to modify based on action
  // If domain was blocked, we add to allowed list (gotBlocked=true)
  // If domain was allowed, we add to blocked list (gotBlocked=false)
  final gotBlocked = action == UiJournalAction.block;

  // Always clean up both exact and wildcard entries first. When a new rule
  // follows, only its confirmation shows.
  final confirmRemoval = option == ActivityRuleOption.automatic;
  if (customlistActor.contains(domainName, wildcard: false)) {
    await customlistActor.remove(m, domainName, false, confirm: confirmRemoval);
  }
  if (customlistActor.contains(domainName, wildcard: true)) {
    await customlistActor.remove(m, domainName, true, confirm: confirmRemoval);
  }

  // Apply the new rule based on selected option
  switch (option) {
    case ActivityRuleOption.automatic:
      // Already removed both entries above, nothing more to do
      break;

    case ActivityRuleOption.allow:
      // Add exact domain only (wildcard: false)
      await customlistActor.addOrRemove(domainName, false, m, gotBlocked: gotBlocked);
      break;

    case ActivityRuleOption.allowWithSubdomains:
      // Add wildcard domain (wildcard: true)
      await customlistActor.addOrRemove(domainName, true, m, gotBlocked: gotBlocked);
      break;
  }
}

void showSelectProfileDialog(BuildContext context,
    {required JsonDevice device, Function(JsonProfile)? onSelected}) {
  showDefaultDialog(
    context,
    title: Text("family profile action select".i18n),
    content: (context) => ProfileDialog(
        deviceTag: device.deviceTag,
        onSelected: onSelected != null
            ? (profile) {
                Navigator.of(context).pop();
                onSelected.call(profile);
              }
            : null),
    actions: (context) => [],
  );
}

void showPauseDialog(BuildContext context, {required Function(Duration?) onSelected}) {
  showDefaultDialog(
    context,
    title: Text("home power off menu header".i18n),
    content: (context) => PauseDialog(
      onSelected: onSelected,
    ),
    actions: (context) => [],
  );
}

void showConfirmDialog(BuildContext context, String name, {required Function() onConfirm}) {
  showDefaultDialog(
    context,
    title: Text("family device action delete".i18n),
    content: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text("family device delete confirm".i18n.withParams(name)),
      ],
    ),
    actions: (context) => [
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action cancel".i18n),
      ),
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
          onConfirm();
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action delete".i18n,
            style: TextStyle(color: context.theme.textBlocked)),
      ),
    ],
  );
}

void showRenameDialog(BuildContext context, String what, String? name,
    {required Function(String) onConfirm, Function()? onCancel}) {
  final TextEditingController ctrl = TextEditingController(text: name);

  showDefaultDialog(
    context,
    title: Text(_getTitle(what, name)),
    content: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_getBrief(what)),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(12.0),
          child: Material(
            child: TextField(
              controller: ctrl,
              // Grab focus on open. When this dialog is shown over a
              // showCupertinoModalBottomSheet (e.g. the rule editor's +New
              // flow), the sheet's gesture layer can swallow the tap that
              // would otherwise focus the field, leaving `ctrl.text` empty on
              // confirm. Autofocus makes the field acquire focus regardless.
              autofocus: true,
              decoration: InputDecoration(
                filled: true,
                fillColor: context.theme.bgColor,
                focusColor: context.theme.bgColor,
                hoverColor: context.theme.bgColor,
                contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    actions: (context) => [
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
          onCancel?.call();
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action cancel".i18n),
      ),
      TextButton(
        onPressed: () {
          // Trim centrally so every rename surface (device / profile /
          // +New) gets a clean name and a whitespace-only entry can't be
          // saved. Keep the dialog open on an empty-after-trim value
          // instead of confirming a blank rename.
          final trimmed = ctrl.text.trim();
          if (trimmed.isEmpty) return;
          Navigator.of(context).pop();
          onConfirm(trimmed);
        },
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(0.0),
          ),
        ),
        child: Text("universal action save".i18n),
      ),
    ],
  );
}

String _getTitle(String what, String? name) {
  if (what == "device") {
    if (name == null) {
      return "family dialog title new device".i18n;
    } else {
      return "family dialog title rename device".i18n;
    }
  } else {
    if (name == null) {
      return "family dialog title new profile".i18n;
    } else {
      return "family dialog title rename profile".i18n;
    }
  }
}

String _getBrief(String what) {
  if (what == "device") {
    return "family dialog brief device".i18n;
  } else {
    return "family dialog brief profile".i18n;
  }
}

void showAddExceptionDialog(
  BuildContext context, {
  required Function(String entry, bool blocked) onConfirm,
}) {
  final TextEditingController _ctrl = TextEditingController(text: "");
  final ValueNotifier<bool> _isBlocked = ValueNotifier<bool>(true);

  showDefaultDialog(
    context,
    title: Text("dialog exception add title".i18n),
    content: (context) => ValueListenableBuilder<bool>(
      valueListenable: _isBlocked,
      builder: (context, blocked, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("dialog exception add text".i18n),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(12.0),
              child: MergeSemantics(
                child: Semantics(
                  identifier: AutomationIds.exceptionDomainInput,
                  textField: true,
                  child: Material(
                    child: TextField(
                      controller: _ctrl,
                      // A domain, not prose: no capital first letter or
                      // autocorrected words for the API to reject.
                      keyboardType: TextInputType.url,
                      textCapitalization: TextCapitalization.none,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: context.theme.bgColor,
                        focusColor: context.theme.bgColor,
                        hoverColor: context.theme.bgColor,
                        contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(12.0),
              child: Container(
                color: context.theme.bgColor,
                child: BlokadaSegmentedControl<bool>(
                  groupValue: blocked,
                  onValueChanged: (value) {
                    if (value != null) {
                      _isBlocked.value = value;
                    }
                  },
                  children: {
                    true: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text(
                        "userdenied action block".i18n,
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    false: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text(
                        "userdenied action allow".i18n,
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  },
                ),
              ),
            ),
          ],
        );
      },
    ),
    actions: (context) => [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text("universal action cancel".i18n),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: _isBlocked,
        builder: (context, blocked, _) {
          return MergeSemantics(
            child: Semantics(
              identifier: AutomationIds.exceptionSaveButton,
              button: true,
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  onConfirm(_ctrl.text, blocked);
                },
                child: Text("universal action save".i18n),
              ),
            ),
          );
        },
      ),
    ],
  );
}

void showInputDialog(
  BuildContext context, {
  required String title,
  required String desc,
  required String inputValue,
  required Function(String) onConfirm,
  WidgetBuilder? below,
}) {
  final TextEditingController _ctrl = TextEditingController(text: inputValue);

  showDefaultDialog(
    context,
    title: Text(title),
    content: (context) => Container(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(desc),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(12.0),
            child: Material(
              child: TextField(
                controller: _ctrl,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: context.theme.bgColor,
                  focusColor: context.theme.bgColor,
                  hoverColor: context.theme.bgColor,
                  contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: context.theme.bgColor, width: 0.0),
                  ),
                ),
              ),
            ),
          ),
          if (below != null) ...[
            const SizedBox(height: 8),
            below(context),
          ],
        ],
      ),
    ),
    actions: (context) => [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text("universal action cancel".i18n),
      ),
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
          onConfirm(_ctrl.text);
        },
        child: Text("universal action save".i18n),
      ),
    ],
  );
}

void showAccountIdDialog(BuildContext context, String accountId) {
  showDefaultDialog(
    context,
    title: Text("account label id".i18n),
    content: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(accountId),
      ],
    ),
    actions: (context) => [
      TextButton(
        onPressed: () {
          Core.get<ToastActor>().copy(accountId, Markers.userTap);
          Navigator.of(context).pop();
        },
        child: Text("universal action copy".i18n),
      ),
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
        },
        child: Text("universal action close".i18n),
      ),
    ],
  );
}

// With [shareLog], a second action offers the log, for failures that need
// our help to understand rather than a retry.
void showErrorDialog(BuildContext context, String? description,
    {bool shareLog = false}) {
  showDefaultDialog(
    context,
    title: Text("alert error header".i18n),
    content: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(description ?? "error unknown".i18n),
      ],
    ),
    actions: (context) => [
      if (shareLog)
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            Core.get<CommandStore>()
                .onCommand(CommandName.shareLog.name, Markers.userTap);
          },
          child: Text("universal action share log".i18n),
        ),
      TextButton(
        onPressed: () {
          Navigator.of(context).pop();
        },
        child: Text("universal action close".i18n),
      ),
    ],
  );
}

// Returns when the dialog closes, including a barrier dismissal that answered
// neither action, so callers that must react to "no answer" can await it.
Future<void> showDefaultDialog(
  context, {
  required Text title,
  required Widget Function(BuildContext) content,
  required List<Widget> Function(BuildContext) actions,
}) {
  return io.Platform.isIOS || io.Platform.isMacOS
      ? showCupertinoDialog<String>(
          context: context,
          barrierDismissible: true,
          builder: (BuildContext context) => CupertinoAlertDialog(
            title: title,
            content: content(context),
            actions: actions(context),
          ),
        )
      : showDialog(
          context: context,
          barrierDismissible: true,
          builder: (BuildContext context) => AlertDialog(
            title: title,
            backgroundColor: context.theme.panelBackground,
            content: content(context),
            actions: actions(context),
          ),
        );
}
