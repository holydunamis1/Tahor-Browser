import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/models/site_setting.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/browser/site_settings_sheet.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/empty_state.dart';
import '../widgets/core/icon_chip.dart';
import '../widgets/core/premium_dialog.dart';
import '../widgets/core/premium_row.dart';
import '../widgets/core/primary_button.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/icons/semantic_icons.dart';

/// What differs from the defaults for [setting], as one line: for example
/// "JavaScript off, Camera blocked". Only what was changed is named.
String siteSummary(SiteSetting setting, AppLocalizations l10n) {
  String permission(SitePermissionKind kind, String name) {
    return switch (setting.permissionFor(kind)) {
      SitePermission.allow => l10n.siteSettingsPermissionAllowed(name),
      SitePermission.deny => l10n.siteSettingsPermissionBlocked(name),
      SitePermission.ask => '',
    };
  }

  final List<String> notes = <String>[
    if (!setting.jsEnabled) l10n.siteSettingsJsOff,
    if (!setting.adblockEnabled) l10n.siteSettingsAdblockOff,
    if (setting.desktopMode == true) l10n.siteSettingsDesktop,
    if (setting.desktopMode == false) l10n.siteSettingsMobile,
    permission(SitePermissionKind.camera, l10n.permissionCamera),
    permission(SitePermissionKind.microphone, l10n.permissionMicrophone),
    permission(SitePermissionKind.location, l10n.permissionLocation),
  ].where((String s) => s.isNotEmpty).toList();
  return notes.join(', ');
}

/// The sites that have settings of their own. Tapping one edits it; removing
/// one sends it back to the defaults.
class SiteSettingsScreen extends StatelessWidget {
  const SiteSettingsScreen({super.key});

  Future<void> _confirmClear(BuildContext context) async {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    final bool? confirmed = await showPremiumDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => PremiumDialog(
        title: l10n.siteSettingsClearTitle,
        message: l10n.siteSettingsClearBody,
        primary: DialogAction(
          label: l10n.siteSettingsClearAll,
          destructive: true,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
        secondary: DialogAction(
          label: l10n.dialogCancel,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
      ),
    );
    if (confirmed == true) {
      await deps.siteSettings.clearAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: deps.siteSettings,
      builder: (BuildContext context, Widget? _) {
        final List<SiteSetting> sites = deps.siteSettings.overrides;
        return AppScaffold(
          top: ScreenNavBar(
            title: l10n.siteSettingsTitle,
            onBack: () => Navigator.of(context).pop(),
            actions: <Widget>[
              if (sites.isNotEmpty)
                TextActionButton(
                  label: l10n.siteSettingsClearAll,
                  destructive: true,
                  onPressed: () => unawaited(_confirmClear(context)),
                ),
            ],
          ),
          body: sites.isEmpty
              ? EmptyState(
                  glyph: AppIcons.globe,
                  title: l10n.siteSettingsEmptyTitle,
                  subtitle: l10n.siteSettingsEmptyBody,
                )
              : ListView(
                  children: <Widget>[
                    for (final SiteSetting site in sites)
                      PremiumRow(
                        key: ValueKey<String>('site-${site.host}'),
                        title: site.host,
                        subtitle: siteSummary(site, l10n),
                        leading: AppIcons.globe,
                        onTap: () => unawaited(
                          showSiteSettingsSheet(
                            context: context,
                            deps: deps,
                            host: site.host,
                          ),
                        ),
                        trailing: IconChip(
                          glyph: AppIcons.delete,
                          semanticLabel: l10n.siteSettingsRemove,
                          onTap: () {
                            unawaited(deps.siteSettings.remove(site.host));
                            deps.feedback.show(
                              l10n.siteSettingsRemoved(site.host),
                            );
                          },
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
