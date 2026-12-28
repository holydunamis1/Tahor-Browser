import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/constants/spacing.dart';
import '../core/models/bookmark.dart';
import '../core/models/bookmark_folder.dart';
import '../l10n/l10n_extensions.dart';
import '../widgets/browser/bookmark_edit_sheet.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/empty_state.dart';
import '../widgets/core/premium_dialog.dart';
import '../widgets/core/premium_row.dart';
import '../widgets/core/premium_text_field.dart';
import '../widgets/core/primary_button.dart';
import '../widgets/core/screen_nav_bar.dart';
import '../widgets/icons/semantic_icons.dart';

/// Folders, then the bookmarks outside them. Opening a folder lists its own.
class BookmarksScreen extends StatefulWidget {
  const BookmarksScreen({super.key});

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  String? _folderId;

  /// Asks for a folder's name; null when dismissed.
  Future<String?> _askName(String title, String initial) async {
    final TextEditingController name = TextEditingController(text: initial);
    final l10n = context.l10n;
    final String? result = await showPremiumDialog<String>(
      context: context,
      builder: (BuildContext dialog) => PremiumDialog(
        title: title,
        content: PremiumTextField(
          controller: name,
          hintText: l10n.bookmarkFolderName,
          semanticLabel: l10n.bookmarkFolderName,
          autofocus: true,
        ),
        primary: DialogAction(
          label: l10n.downloadSave,
          onPressed: () => Navigator.of(dialog).pop(name.text),
        ),
        secondary: DialogAction(
          label: l10n.dialogCancel,
          onPressed: () => Navigator.of(dialog).pop(),
        ),
      ),
    );
    // Disposed after the dialog's closing animation has let go of it.
    WidgetsBinding.instance.addPostFrameCallback((_) => name.dispose());
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final deps = AppScope.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: deps.bookmarks,
      builder: (BuildContext context, Widget? _) {
        final BookmarkFolder? folder = deps.bookmarks.folders
            .where((BookmarkFolder f) => f.id == _folderId)
            .firstOrNull;
        final List<BookmarkFolder> folders = folder == null
            ? deps.bookmarks.folders
            : const <BookmarkFolder>[];
        final List<Bookmark> marks = <Bookmark>[
          for (final Bookmark b in deps.bookmarks.bookmarks)
            if (b.folderId == folder?.id) b,
        ];
        return PopScope<void>(
          canPop: folder == null,
          onPopInvokedWithResult: (bool popped, void _) {
            if (!popped) {
              setState(() => _folderId = null);
            }
          },
          child: AppScaffold(
            top: ScreenNavBar(
              title: folder?.name ?? l10n.bookmarksTitle,
              onBack: () => Navigator.of(context).maybePop(),
            ),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Wrap(
                  alignment: WrapAlignment.end,
                  children: <Widget>[
                    if (folder == null)
                      TextActionButton(
                        label: l10n.bookmarkNewFolder,
                        onPressed: () async {
                          final String? name = await _askName(
                            l10n.bookmarkNewFolder,
                            '',
                          );
                          if (name != null) {
                            await deps.bookmarks.createFolder(name);
                          }
                        },
                      )
                    else ...<Widget>[
                      TextActionButton(
                        label: l10n.bookmarkRenameFolder,
                        onPressed: () async {
                          final String? name = await _askName(
                            l10n.bookmarkRenameFolder,
                            folder.name,
                          );
                          if (name != null) {
                            await deps.bookmarks.renameFolder(folder.id, name);
                          }
                        },
                      ),
                      TextActionButton(
                        label: l10n.bookmarkDeleteFolder,
                        destructive: true,
                        onPressed: () {
                          setState(() => _folderId = null);
                          unawaited(deps.bookmarks.deleteFolder(folder.id));
                        },
                      ),
                    ],
                  ],
                ),
                Expanded(
                  child: folders.isEmpty && marks.isEmpty
                      ? EmptyState(
                          glyph: AppIcons.bookmark,
                          title: l10n.bookmarksEmptyTitle,
                          subtitle: l10n.bookmarksEmptyBody,
                        )
                      : ListView(
                          padding: AppInsets.only(bottom: Spacing.m),
                          children: <Widget>[
                            for (final BookmarkFolder f in folders)
                              PremiumRow(
                                title: f.name,
                                leading: AppIcons.folder,
                                onTap: () => setState(() => _folderId = f.id),
                              ),
                            for (final Bookmark b in marks)
                              PremiumRow(
                                key: ValueKey<String>('bookmark-${b.id}'),
                                title: b.label,
                                subtitle: b.url,
                                leading: AppIcons.bookmark,
                                showChevron: false,
                                onTap: () {
                                  Navigator.of(context).pop();
                                  deps.tabs.navigate(b.url);
                                },
                                trailing: TextActionButton(
                                  label: l10n.bookmarkEdit,
                                  onPressed: () => unawaited(
                                    showBookmarkEditSheet(
                                      context: context,
                                      deps: deps,
                                      bookmark: b,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
