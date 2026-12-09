import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/constants/app_constants.dart';
import '../core/constants/route_names.dart';
import '../core/constants/spacing.dart';
import '../core/theme/theme_builder.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/premium_row.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/icons/semantic_icons.dart';

/// Version, support, licences and what to expect. Privacy policy and support
/// pages are linked once the website has them (D-127).
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  Future<void> _writeToSupport(BuildContext context) async {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    final String subject = l10n.aboutMailSubject(deps.appInfo.version);
    final Uri mail = Uri(
      scheme: 'mailto',
      path: AppConstants.supportEmail,
      query: 'subject=${Uri.encodeComponent(subject)}',
    );
    final bool opened = await deps.launcher.openExternalApp(mail);
    if (!opened) {
      deps.feedback.show(
        l10n.aboutNoMailApp(AppConstants.supportEmail),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return AppScaffold(
      top: ScreenNavBar(
        title: l10n.aboutTitle,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: ListView(
        children: <Widget>[
          Padding(
            padding: AppInsets.all(Spacing.l),
            child: Column(
              children: <Widget>[
                Semantics(
                  header: true,
                  child: Text(
                    l10n.appName,
                    textAlign: TextAlign.center,
                    style: theme.text.title2.copyWith(
                      color: theme.palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: Spacing.xs),
                Text(
                  l10n.aboutVersion(
                    deps.appInfo.version,
                    deps.appInfo.buildNumber,
                  ),
                  textAlign: TextAlign.center,
                  style: theme.text.footnote.copyWith(
                    color: theme.palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          PremiumRow(
            title: l10n.aboutSupportEmail,
            subtitle: AppConstants.supportEmail,
            leading: AppIcons.info,
            onTap: () => unawaited(_writeToSupport(context)),
          ),
          PremiumRow(
            title: l10n.aboutLicences,
            leading: AppIcons.reader,
            onTap: () =>
                Navigator.of(context).pushNamed<void>(RouteNames.licences),
          ),
          Padding(
            padding: AppInsets.all(Spacing.m),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.palette.bgSecondary,
                borderRadius: theme.radii.cardRadius,
              ),
              child: Padding(
                padding: AppInsets.all(Spacing.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      l10n.aboutLimitsTitle,
                      style: theme.text.headline.copyWith(
                        color: theme.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: Spacing.xs),
                    Text(
                      l10n.aboutLimitsBody,
                      style: theme.text.body.copyWith(
                        color: theme.palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One package's licence text.
@immutable
class LicenceEntry {
  const LicenceEntry(this.packages, this.paragraphs);

  final List<String> packages;
  final List<String> paragraphs;
}

/// Every licence the app carries, grouped as the framework gives them: the
/// packages that share a text, and the text. Sorted by first package.
Future<List<LicenceEntry>> collectLicences() async {
  final List<LicenceEntry> entries = <LicenceEntry>[];
  await for (final LicenseEntry entry in LicenseRegistry.licenses) {
    entries.add(
      LicenceEntry(
        entry.packages.toList(),
        entry.paragraphs.map((LicenseParagraph p) => p.text).toList(),
      ),
    );
  }
  entries.sort(
    (LicenceEntry a, LicenceEntry b) =>
        a.packages.join().compareTo(b.packages.join()),
  );
  return entries;
}

/// The ad-blocking list's attribution, then every package's licence.
class LicencesScreen extends StatefulWidget {
  const LicencesScreen({super.key, this.loader = collectLicences});

  /// Where the licences come from; tests give their own.
  final Future<List<LicenceEntry>> Function() loader;

  @override
  State<LicencesScreen> createState() => _LicencesScreenState();
}

class _LicencesScreenState extends State<LicencesScreen> {
  late final Future<List<LicenceEntry>> _licences = widget.loader();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = AppTheme.of(context);
    return AppScaffold(
      top: ScreenNavBar(
        title: l10n.aboutLicencesTitle,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: FutureBuilder<List<LicenceEntry>>(
        future: _licences,
        builder:
            (BuildContext context, AsyncSnapshot<List<LicenceEntry>> snapshot) {
              final List<LicenceEntry> entries =
                  snapshot.data ?? const <LicenceEntry>[];
              return ListView.builder(
                itemCount: entries.length + 1,
                itemBuilder: (BuildContext context, int index) {
                  if (index == 0) {
                    return Padding(
                      padding: AppInsets.all(Spacing.m),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            l10n.aboutBlocklistTitle,
                            style: theme.text.headline.copyWith(
                              color: theme.palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: Spacing.xs),
                          Text(
                            l10n.aboutBlocklistBody,
                            style: theme.text.footnote.copyWith(
                              color: theme.palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final LicenceEntry entry = entries[index - 1];
                  return Padding(
                    padding: AppInsets.all(Spacing.m),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          entry.packages.join(', '),
                          style: theme.text.callout.copyWith(
                            color: theme.palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: Spacing.xs),
                        Text(
                          entry.paragraphs.join('\n\n'),
                          style: theme.text.caption.copyWith(
                            color: theme.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
      ),
    );
  }
}
