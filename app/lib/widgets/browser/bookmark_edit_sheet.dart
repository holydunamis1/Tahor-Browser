import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/app_scope.dart';
import '../../core/constants/spacing.dart';
import '../../core/models/bookmark.dart';
import '../../core/models/bookmark_folder.dart';
import '../../l10n/l10n_extensions.dart';
import '../core/premium_bottom_sheet.dart';
import '../core/premium_chip.dart';
import '../core/premium_text_field.dart';
import '../core/primary_button.dart';

/// Changes a bookmark's title, address and folder, or deletes it.
Future<void> showBookmarkEditSheet({
  required BuildContext context,
  required AppDependencies deps,
  required Bookmark bookmark,
}) => showPremiumBottomSheet<void>(
  context: context,
  title: context.l10n.bookmarkEditTitle,
  builder: (BuildContext sheet) =>
      _BookmarkForm(deps: deps, bookmark: bookmark),
);

class _BookmarkForm extends StatefulWidget {
  const _BookmarkForm({required this.deps, required this.bookmark});

  final AppDependencies deps;
  final Bookmark bookmark;

  @override
  State<_BookmarkForm> createState() => _BookmarkFormState();
}

class _BookmarkFormState extends State<_BookmarkForm> {
  late final TextEditingController _title = TextEditingController(
    text: widget.bookmark.title,
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.bookmark.url,
  );
  late String? _folderId = widget.bookmark.folderId;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    super.dispose();
  }

  void _save() {
    final String url = _url.text.trim();
    unawaited(
      widget.deps.bookmarks.update(
        widget.bookmark.copyWith(
          title: _title.text.trim(),
          // An emptied address keeps the old one.
          url: url.isEmpty ? null : url,
          folderId: _folderId,
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  Widget _folder(String? id, String label) => PremiumChip(
    label: label,
    selected: _folderId == id,
    onTap: () => setState(() => _folderId = id),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final List<BookmarkFolder> folders = widget.deps.bookmarks.folders;
    return Padding(
      padding: AppInsets.all(Spacing.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PremiumTextField(
            controller: _title,
            semanticLabel: l10n.bookmarkName,
            hintText: l10n.bookmarkName,
          ),
          const SizedBox(height: Spacing.s),
          PremiumTextField(
            controller: _url,
            semanticLabel: l10n.bookmarkAddress,
            hintText: l10n.bookmarkAddress,
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          if (folders.isNotEmpty) ...<Widget>[
            const SizedBox(height: Spacing.s),
            Wrap(
              spacing: Spacing.s,
              runSpacing: Spacing.s,
              children: <Widget>[
                _folder(null, l10n.bookmarkNoFolder),
                for (final BookmarkFolder f in folders) _folder(f.id, f.name),
              ],
            ),
          ],
          const SizedBox(height: Spacing.m),
          PrimaryButton(label: l10n.downloadSave, onPressed: _save),
          const SizedBox(height: Spacing.s),
          Center(
            child: TextActionButton(
              label: l10n.downloadRemove,
              destructive: true,
              onPressed: () {
                unawaited(widget.deps.bookmarks.remove(widget.bookmark.id));
                Navigator.of(context).pop();
              },
            ),
          ),
        ],
      ),
    );
  }
}
