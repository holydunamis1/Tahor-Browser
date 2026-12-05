import 'package:flutter/widgets.dart';

import '../../core/app_scope.dart';
import '../../core/constants/route_names.dart';
import '../../core/constants/spacing.dart';
import '../../core/models/site_setting.dart';
import '../../core/theme/theme_builder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/premium_card.dart';
import '../core/premium_dialog.dart';
import '../core/section_header.dart';
import '../icons/semantic_icons.dart';
import '../settings/setting_choice_tile.dart';
import '../settings/setting_switch.dart';

/// The sheet the shield opens: the site, then what can differ for it, which
/// is JavaScript, ad blocking, desktop version, and the answers stored for
/// camera, microphone and location. A way to the full ad blocking screen
/// stays at the end.
Future<void> showSiteSettingsSheet({
  required BuildContext context,
  required AppDependencies deps,
  required String host,
}) {
  return showPremiumBottomSheet<void>(
    context: context,
    title: context.l10n.siteSheetTitle,
    builder: (BuildContext sheetContext) => SiteSettingsSheetBody(
      deps: deps,
      host: host,
      onMoreAdBlocking: () {
        Navigator.of(sheetContext).pop();
        Navigator.of(context).pushNamed<void>(RouteNames.adblock);
      },
    ),
  );
}

/// The content of the site settings sheet, apart from the sheet itself.
class SiteSettingsSheetBody extends StatelessWidget {
  const SiteSettingsSheetBody({
    super.key,
    required this.deps,
    required this.host,
    required this.onMoreAdBlocking,
  });

  final AppDependencies deps;
  final String host;
  final VoidCallback onMoreAdBlocking;

  AppIconGlyph _glyph(SitePermissionKind kind) => switch (kind) {
    SitePermissionKind.camera => AppIcons.camera,
    SitePermissionKind.microphone => AppIcons.microphone,
    SitePermissionKind.location => AppIcons.location,
  };

  String _label(BuildContext context, SitePermissionKind kind) =>
      switch (kind) {
        SitePermissionKind.camera => context.l10n.permissionCamera,
        SitePermissionKind.microphone => context.l10n.permissionMicrophone,
        SitePermissionKind.location => context.l10n.permissionLocation,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        deps.adblock,
        deps.siteSettings,
      ]),
      builder: (BuildContext context, Widget? _) {
        final SiteSetting site = deps.siteSettings.forHost(host);
        return SingleChildScrollView(
          child: Padding(
            padding: AppInsets.symmetric(
              horizontal: Spacing.m,
              vertical: Spacing.s,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text.callout.copyWith(
                    color: theme.palette.textSecondary,
                  ),
                ),
                SettingSwitch(
                  title: l10n.siteJavascript,
                  subtitle: site.jsEnabled ? null : l10n.siteJavascriptOff,
                  glyph: AppIcons.reader,
                  value: site.jsEnabled,
                  onChanged: (bool on) => deps.siteSettings.update(
                    host,
                    (SiteSetting s) => s.copyWith(jsEnabled: on),
                  ),
                ),
                SettingSwitch(
                  title: l10n.shieldSwitch,
                  subtitle: deps.adblock.enabled ? null : l10n.shieldGlobalOff,
                  glyph: AppIcons.shieldCheck,
                  value: site.adblockEnabled,
                  onChanged: (bool on) =>
                      deps.siteSettings.setAdblock(host, enabled: on),
                ),
                SettingSwitch(
                  title: l10n.siteDesktop,
                  subtitle: l10n.siteDesktopHint,
                  glyph: (site.desktopMode ?? false)
                      ? AppIcons.desktop
                      : AppIcons.mobile,
                  value: site.desktopMode ?? false,
                  onChanged: (bool on) => deps.siteSettings.update(
                    host,
                    (SiteSetting s) => s.copyWith(desktopMode: on),
                  ),
                ),
                SectionHeader(l10n.sitePermissions),
                for (final SitePermissionKind kind in SitePermissionKind.values)
                  SettingChoiceTile<SitePermission>(
                    title: _label(context, kind),
                    glyph: _glyph(kind),
                    value: site.permissionFor(kind),
                    choices: <SettingChoice<SitePermission>>[
                      SettingChoice<SitePermission>(
                        value: SitePermission.ask,
                        label: l10n.permissionAsk,
                      ),
                      SettingChoice<SitePermission>(
                        value: SitePermission.allow,
                        label: l10n.permissionAllow,
                      ),
                      SettingChoice<SitePermission>(
                        value: SitePermission.deny,
                        label: l10n.permissionBlock,
                      ),
                    ],
                    onChanged: (SitePermission value) =>
                        deps.siteSettings.update(
                          host,
                          (SiteSetting s) => s.withPermission(kind, value),
                        ),
                  ),
                const SizedBox(height: Spacing.s),
                PremiumCard(
                  label: l10n.shieldMoreSettings,
                  leading: AppIcons.settings,
                  onTap: onMoreAdBlocking,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A person's answer to a permission prompt.
class PermissionDecision {
  const PermissionDecision({required this.allow, required this.remember});

  final bool allow;

  /// True to store the answer for the site; false to apply it once.
  final bool remember;
}

/// Asks whether [host] may use [kind]. Dismissing the prompt gives null, which
/// the caller treats as a refusal that is not remembered.
Future<PermissionDecision?> showPermissionPrompt({
  required BuildContext context,
  required String host,
  required SitePermissionKind kind,
}) {
  return showPremiumDialog<PermissionDecision>(
    context: context,
    builder: (BuildContext context) =>
        _PermissionPrompt(host: host, kind: kind),
  );
}

class _PermissionPrompt extends StatefulWidget {
  const _PermissionPrompt({required this.host, required this.kind});

  final String host;
  final SitePermissionKind kind;

  @override
  State<_PermissionPrompt> createState() => _PermissionPromptState();
}

class _PermissionPromptState extends State<_PermissionPrompt> {
  bool _remember = true;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final String title = switch (widget.kind) {
      SitePermissionKind.camera => l10n.permissionPromptCamera(widget.host),
      SitePermissionKind.microphone => l10n.permissionPromptMicrophone(
        widget.host,
      ),
      SitePermissionKind.location => l10n.permissionPromptLocation(widget.host),
    };
    return PremiumDialog(
      title: title,
      content: SettingSwitch(
        title: l10n.permissionPromptRemember,
        value: _remember,
        onChanged: (bool on) => setState(() => _remember = on),
      ),
      primary: DialogAction(
        label: l10n.permissionPromptAllow,
        onPressed: () =>
            Navigator.of(context)
                .pop(PermissionDecision(allow: true, remember: _remember)),
      ),
      secondary: DialogAction(
        label: l10n.permissionPromptDeny,
        onPressed: () =>
            Navigator.of(context)
                .pop(PermissionDecision(allow: false, remember: _remember)),
      ),
    );
  }
}
