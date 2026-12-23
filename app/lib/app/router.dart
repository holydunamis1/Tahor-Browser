import 'package:flutter/widgets.dart';

import '../core/constants/route_names.dart';
import '../screens/about_screen.dart';
import '../screens/adblock_settings_screen.dart';
import '../screens/bookmarks_screen.dart';
import '../screens/browser_screen.dart';
import '../screens/history_screen.dart';
import '../screens/downloads_screen.dart';
import '../screens/pdf_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/site_settings_screen.dart';
import '../screens/tabs_screen.dart';
import '../widgets/core/app_page_route.dart';

/// Named routes. The first screen appears at once; every other screen uses
/// the app's page transition.
abstract final class AppRoutes {
  static Route<dynamic>? generate(RouteSettings settings) {
    switch (settings.name) {
      case RouteNames.browser:
        return PageRouteBuilder<void>(
          settings: settings,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (BuildContext context, _, _) => const BrowserScreen(),
        );
      case RouteNames.adblock:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const AdblockSettingsScreen(),
        );
      case RouteNames.tabs:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const TabsScreen(),
        );
      case RouteNames.siteSettings:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const SiteSettingsScreen(),
        );
      case RouteNames.history:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const HistoryScreen(),
        );
      case RouteNames.bookmarks:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const BookmarksScreen(),
        );
      case RouteNames.downloads:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const DownloadsScreen(),
        );
      case RouteNames.about:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const AboutScreen(),
        );
      case RouteNames.licences:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const LicencesScreen(),
        );
      case RouteNames.pdf:
        final Object? url = settings.arguments;
        if (url is! Uri) {
          return null;
        }
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => PdfScreen(url: url),
        );
      case RouteNames.settings:
        return AppPageRoute<void>(
          settings: settings,
          builder: (BuildContext context) => const SettingsScreen(),
        );
    }
    return null;
  }
}
