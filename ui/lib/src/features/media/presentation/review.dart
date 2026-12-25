import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, IntProperty;
import "package:image_picker/image_picker.dart" show XFile;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../composer/presentation/attach_panel.dart"
    show isVideoPick, pickThumb;
import "../data/staged_drafts.dart" show DraftPick;

typedef ReviewPick = DraftPick;

/// Keep edits local to the dialog until Done. Back or Cancel discards
/// the edits without changing the staged files or their order.
Future<List<ReviewPick>?> reviewMedia(
  BuildContext context,
  List<ReviewPick> items,
) => showLoomDialog<List<ReviewPick>>(
  context: context,
  constraints: const BoxConstraints(maxWidth: 620),
  builder: (_) => _Review(items),
);

class _Review extends StatefulWidget {
  const new(this.items);
  final List<ReviewPick> items;

  @override
  State<_Review> createState() => _ReviewState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty("count", items.length));
  }
}

class _Entry {
  new(ReviewPick pick)
    : id = pick.id,
      file = pick.file,
      caption = TextEditingController(text: pick.caption);

  final String id;
  final XFile file;
  final TextEditingController caption;
  late final String title = file.name.isNotEmpty
      ? file.name
      : isVideoPick(file)
      ? "Video"
      : file.mimeType?.startsWith("image/") == true
      ? "Photo"
      : "Document";
}

class _ReviewState extends State<_Review> {
  late final List<_Entry> _rows = widget.items.map(_Entry.new).toList();

  @override
  void dispose() {
    for (final _Entry row in _rows) {
      row.caption.dispose();
    }
    super.dispose();
  }

  void _move(int from, int to) {
    if (from == to) return;
    setState(() => _rows.insert(to, _rows.removeAt(from)));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Review attachments",
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Text(
                      "${_rows.length}",
                      style: figures.copyWith(color: context.muted),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  onReorderItem: _move,
                  itemCount: _rows.length,
                  itemBuilder: (context, i) {
                    final _Entry row = _rows[i];
                    return Padding(
                      key: ObjectKey(row),
                      padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 8, right: 12),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: ColoredBox(
                                color: colors.surfaceContainerHighest,
                                child: SizedBox.square(
                                  dimension: 64,
                                  child: pickThumb(row.file, size: 64),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    // Keep all three 48 dp controls reachable
                                    // when split-screen leaves too little room
                                    // beside the thumbnail for a single row.
                                    final double width = constraints.maxWidth;
                                    final bool inline =
                                        _rows.length > 1 && width >= 216;
                                    return Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        SizedBox(
                                          width: inline ? width - 144 : width,
                                          child: Text(
                                            row.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall,
                                          ),
                                        ),
                                        if (_rows.length > 1) ...[
                                          IconButton(
                                            tooltip: "Move ${row.title} up",
                                            onPressed: i == 0
                                                ? null
                                                : () => _move(i, i - 1),
                                            icon: const Icon(
                                              Symbols.arrow_upward_rounded,
                                              size: 20,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: "Move ${row.title} down",
                                            onPressed: i == _rows.length - 1
                                                ? null
                                                : () => _move(i, i + 1),
                                            icon: const Icon(
                                              Symbols.arrow_downward_rounded,
                                              size: 20,
                                            ),
                                          ),
                                          ReorderableDragStartListener(
                                            index: i,
                                            child: Tooltip(
                                              message: "Drag to reorder",
                                              child: Container(
                                                color: Colors.transparent,
                                                width: 48,
                                                height: 48,
                                                child: Icon(
                                                  Symbols.drag_handle_rounded,
                                                  color: context.muted,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    );
                                  },
                                ),
                                TextField(
                                  controller: row.caption,
                                  minLines: 1,
                                  maxLines: 3,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  decoration: const InputDecoration(
                                    hintText: "Add a caption",
                                    isDense: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 16, 12),
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 12,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text("Cancel"),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, [
                        for (final row in _rows)
                          (
                            id: row.id,
                            file: row.file,
                            caption: row.caption.text,
                          ),
                      ]),
                      child: const Text("Done"),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
