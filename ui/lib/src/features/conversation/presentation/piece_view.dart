import "dart:convert";
import "dart:math" show Random;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../shared/untrusted_text.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/derived.dart";
import "../application/piece_state.dart";
import "../domain/agent_diff.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_run.dart";
import "../domain/piece_history.dart";
import "agent_review.dart";
import "chat_history.dart";

typedef PieceSend = Future<void> Function(
  String name,
  Object value,
  String text,
);

@Dependencies([currentChat, ChatHistory])
class PieceView extends HookConsumerWidget {
  const new(this.event, this.fallback, {this.docked = false, super.key});
  final bool docked;
  final Event event;
  final Widget fallback;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DiagnosticsProperty<bool>("docked", docked));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ChatEntry chat = ref.watch(currentChatProvider);
    final ConversationPiecesProvider provider = conversationPiecesProvider(
      session,
      chat.person.id,
      thread: chat.thread,
    );
    final PieceIndex index = ref.watch(provider);
    final PieceLocation source = (room: event.roomId, event: event.eventId!);
    final PieceHistory? history = index.links[source];
    final ValueNotifier<int?> past = useState<int?>(null);

    final ValueNotifier<String?> error = useState<String?>(null);
    if (history == null) {
      final List<AgentDiff> diffs = diffFiles(event);
      if (diffs.isNotEmpty) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            fallback,
            for (final diff in diffs) diffCard(context, event, diff),
          ],
        );
      }
      if (artifact(event) case final tag?) {
        return Card.filled(
          color: Theme.of(context).colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Symbols.layers_rounded),
                title: Text(tag.title),
                subtitle: Text("${tag.kind} · v${tag.rev}"),
              ),
              Padding(padding: const EdgeInsets.all(12), child: fallback),
            ],
          ),
        );
      }
      final String? issue = index.errors[source];
      return issue == null
          ? fallback
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                fallback,
                ListTile(
                  leading: const Icon(Symbols.info_rounded),
                  title: const Text("Widget unavailable"),
                  subtitle: Text(issue),
                ),
              ],
            );
    }
    if (history.home != source) {
      return TextButton.icon(
        icon: const Icon(Symbols.layers_rounded),
        label: Text(error.value ?? "Updated ${history.current.title} · Show"),
        onPressed: () async {
          final bool found = await ref
              .read(chatHistoryProvider.notifier)
              .openMessage(room: history.home.room, id: history.home.event);
          if (!found && context.mounted) {
            error.value = "That message isn’t loaded.";
          }
        },
      );
    }
    if (!docked && history.kind == "questions") {
      // A waiting question has a single input surface. Keep its readable
      // message in history, including after the agent closes the request.
      final AgentRun? status = AgentRun.read(
        event,
        (sender) => sender == history.key.sender,
      );
      if (status?.state == RunState.waiting && status!.choices.isEmpty) {
        return fallback;
      }
    }
    final List<PieceVersion> versions = history.versions;
    final int position = (past.value ?? (versions.length - 1)).clamp(
      0,
      versions.length - 1,
    );
    final PieceVersion version = versions[position];
    final latest = position == versions.length - 1;
    final String fingerprint = pieceFingerprint(history, version);
    return HookBuilder(
      key: ValueKey((session, fingerprint)),
      builder: (context) {
        final PieceState state = useMemoized(
          () => PieceState(
            session is PieceStorage ? session as PieceStorage : null,
            fingerprint,
          ),
          [session, fingerprint],
        );
        useEffect(() => state.flush, const []);
        final AsyncSnapshot<PieceState> snapshot = useFuture(
          useMemoized(state.load),
        );
        if (!snapshot.hasData) return fallback;
        return HookBuilder(
          builder: (context) {
            final ValueNotifier<bool> busy = useState(false);
            final ValueNotifier<String?> sent = useState<String?>(
              state.data["sent"] as String?,
            );
            final RoomMessages? messages = chat.thread == null
                ? session
                : session is Threads
                ? (session as Threads).inThread(chat.thread!.root)
                : null;
            Future<void> send(String name, Object value, String text) async {
              if (busy.value ||
                  sent.value != null ||
                  !latest ||
                  messages is! AgentMessages) {
                return;
              }
              final PieceHistory? current = ref.read(provider).links[source];
              if (current == null ||
                  current.home != source ||
                  current.key != history.key ||
                  current.current != version) {
                return;
              }
              final random = Random.secure();
              final String eid = base64UrlEncode(
                List.generate(16, (_) => random.nextInt(256)),
              );
              final String data = jsonEncode({
                "v": 1,
                "ui_id": history.key.id,
                "rev": version.rev,
                "piece": history.kind,
                "name": name,
                "value": value,
                "text": text,
                "eid": eid,
              });
              busy.value = true;
              error.value = null;
              try {
                await (messages! as AgentMessages).sendAgentMessage(
                  roomId: event.roomId,
                  body: "${version.title}: $text",
                  field: "dev.petalnet.loom.ui_event",
                  data: data,
                  replyTo: source.event,
                );
                state
                  ..set("sent", text)
                  ..flush();
                if (context.mounted) sent.value = text;
              } on Object {
                if (context.mounted) {
                  error.value = "Couldn’t confirm delivery. Check the chat before retrying.";
                }
              } finally {
                if (context.mounted) busy.value = false;
              }
            }

            final Widget? piece = _pieceBody(history, version, send, state);
            if (piece == null) return fallback;
            final bool readOnly =
                !latest ||
                busy.value ||
                sent.value != null ||
                messages is! AgentMessages;
            return Card.filled(
              color: Theme.of(context).colorScheme.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            version.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (versions.length > 1) ...[
                          IconButton(
                            tooltip: "Previous version",
                            onPressed: position == 0
                                ? null
                                : () => past.value = position - 1,
                            icon: const Icon(Symbols.chevron_left_rounded),
                          ),
                          Text("v${position + 1}/${versions.length}"),
                          IconButton(
                            tooltip: "Next version",
                            onPressed: latest
                                ? null
                                : () => past.value =
                                      position == versions.length - 2
                                      ? null
                                      : position + 1,
                            icon: const Icon(Symbols.chevron_right_rounded),
                          ),
                        ],
                      ],
                    ),
                    if (!latest) const Text("Previous version · Read only"),
                    ExcludeFocus(
                      excluding: readOnly,
                      child: IgnorePointer(
                        ignoring: readOnly,
                        child: Opacity(
                          opacity: latest ? 1 : .6,
                          child: KeyedSubtree(
                            key: ValueKey(version.rev),
                            child: piece,
                          ),
                        ),
                      ),
                    ),
                    if (error.value case final message?) Text(message),
                    if (sent.value case final result?)
                      Row(
                        children: [
                          Expanded(child: Text("You sent $result")),
                          TextButton(
                            onPressed: () {
                              state.set("sent", null);
                              sent.value = null;
                            },
                            child: const Text("Change"),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

String? _label(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value.length > 512 ||
      plainName(value, max: 512) != value) {
    return null;
  }
  return value;
}

/// Gallery has no active chat route. Keep drafts and sends in the source chat.
Widget? galleryPiece(PieceHistory history) {
  final Widget? body = _pieceBody(
    history,
    history.current,
    (_, _, _) async {},
    PieceState(null, ""),
  );
  if (body == null) return null;
  if (const {"chart", "diagram", "table"}.contains(history.kind)) return body;
  return ExcludeFocus(child: IgnorePointer(child: body));
}

Widget? _pieceBody(
  PieceHistory history,
  PieceVersion version,
  PieceSend send,
  PieceState state,
) => switch (history.kind) {
  "questions" || "choices" => _questions(history, version, send, state),
  "form" => _form(version.data, send, state),
  "cards" ||
  "list" => _items(version.data, send, cards: history.kind == "cards"),
  "chart" => _chart(version.data),
  "diagram" => _diagram(version.data),
  "table" => _table(version.data, state),
  _ => null,
};
Widget? _table(AgentMap data, PieceState state) {
  final Object? columns = data["columns"];
  final Object? rows = data["rows"];
  if (columns is! List<Object?> ||
      columns.isEmpty ||
      columns.length > 12 ||
      rows is! List<Object?> ||
      rows.length > 100) {
    return null;
  }
  final labels = <String>[];
  for (final Object? column in columns) {
    final String? name = _label(column);
    if (name == null) return null;
    labels.add(name);
  }
  final values = <List<String>>[];
  for (final Object? row in rows) {
    if (row is! List<Object?> || row.length != labels.length) return null;
    final cells = <String>[];
    for (final Object? value in row) {
      final String? cell = value is num || value is bool
          ? "$value"
          : value == null || value == ""
          ? ""
          : _label(value);
      if (cell == null) return null;
      cells.add(cell);
    }
    values.add(cells);
  }
  return HookBuilder(
    builder: (context) {
      final ValueNotifier<int?> sort = useState<int?>(
        state.data["sort"] as int?,
      );
      final ValueNotifier<bool> ascending = useState(state.data["up"] != false);
      final ValueNotifier<String> query = useState("");
      final List<List<String>> shown = values
          .where((row) => row.any((v) => v.toLowerCase().contains(query.value)))
          .toList();
      if (sort.value case final int index?) {
        shown.sort((a, b) {
          final num? x = num.tryParse(a[index]);
          final num? y = num.tryParse(b[index]);
          return (x != null && y != null
                  ? x.compareTo(y)
                  : a[index].compareTo(b[index])) *
              (ascending.value ? 1 : -1);
        });
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            decoration: const InputDecoration(hintText: "Filter rows"),
            onChanged: (v) => query.value = v.toLowerCase(),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              sortColumnIndex: sort.value,
              sortAscending: ascending.value,
              columnSpacing: 20,
              columns: [
                for (final label in labels)
                  DataColumn(
                    label: Text(label),
                    onSort: (i, up) {
                      state
                        ..set("sort", i)
                        ..set("up", up);
                      sort.value = i;
                      ascending.value = up;
                    },
                  ),
              ],
              rows: [
                for (final row in shown)
                  DataRow(
                    cells: [for (final cell in row) DataCell(Text(cell))],
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

typedef _Question = ({
  String id,
  String heading,
  String text,
  List<({String label, String? detail})> options,
  bool multi,
  bool other,
});

Widget? _questions(
  PieceHistory history,
  PieceVersion version,
  PieceSend send,
  PieceState state,
) {
  final single = history.kind == "choices";
  final Object? raw = single ? [version.data] : version.data["questions"];
  if (raw is! List<Object?> || raw.isEmpty || raw.length > 12) return null;
  final questions = <_Question>[];
  final ids = <String>{};
  for (final Object? item in raw) {
    if (item is! AgentMap) return null;
    final String? id = single ? "choice" : _label(item["id"]);
    final String? text = _label(
      item["question"] ?? (single ? version.title : null),
    );
    final Object? options = item["options"];
    if (id == null ||
        !ids.add(id) ||
        text == null ||
        options is! List<Object?> ||
        options.length < 2 ||
        options.length > 6) {
      return null;
    }
    final items = <({String label, String? detail})>[];
    final labels = <String>{};
    for (final Object? opt in options) {
      final String? label = _label(opt is AgentMap ? opt["label"] : opt);
      if (label == null || !labels.add(label)) return null;
      items.add((
        label: label,
        detail: opt is AgentMap ? _label(opt["description"]) : null,
      ));
    }
    questions.add((
      id: id,
      heading: _label(item["header"]) ?? text,
      text: text,
      options: items,
      multi: item["multi"] == true,
      other: !single || item["other"] == true,
    ));
  }
  return HookBuilder(
    builder: (context) {
      final ValueNotifier<int> page = useState(state.data["page"] as int? ?? 0);
      final ValueNotifier<Map<String, List<String>>> answers = useState({
        for (final entry
            in (state.data["answers"] as AgentMap? ?? const <String, dynamic>{})
                .entries)
          entry.key: List<String>.from(entry.value as List),
      });
      final ValueNotifier<Map<String, String>> free = useState(
        Map<String, String>.from(
          state.data["free"] as AgentMap? ?? const <String, String>{},
        ),
      );
      useEffect(() {
        void save() {
          state
            ..set("page", page.value)
            ..set("answers", answers.value)
            ..set("free", free.value);
        }

        page.addListener(save);
        answers.addListener(save);
        free.addListener(save);
        return () {
          page.removeListener(save);
          answers.removeListener(save);
          free.removeListener(save);
        };
      }, const []);
      final bool quick = questions.length == 1 && !questions.first.multi;
      List<String> values(_Question q) => [
        ...?answers.value[q.id],
        if (free.value[q.id]?.trim() case final String other
            when other.isNotEmpty)
          other,
      ];
      Future<void> submit() async {
        if (questions.any((q) => values(q).isEmpty)) return;
        final result = <String, Object>{
          for (final q in questions)
            q.id: q.multi ? values(q) : values(q).single,
        };
        final String summary = questions
            .map((q) => "${q.heading} = ${values(q).join(", ")}")
            .join("\n");
        await send(
          single ? "choice" : "answers",
          single ? result["choice"]! : result,
          summary,
        );
      }

      final _Question? q = page.value < questions.length
          ? questions[page.value]
          : null;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!quick)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 4,
                children: [
                  for (var i = 0; i <= questions.length; i++)
                    ChoiceChip(
                      selected: page.value == i,
                      label: Text(
                        i == questions.length ? "Review" : questions[i].heading,
                      ),
                      onSelected: (_) => page.value = i,
                    ),
                ],
              ),
            ),
          if (q != null) ...[
            if (q.text != version.title)
              Text(q.text, style: Theme.of(context).textTheme.titleSmall),
            for (final item in q.options)
              ListTile(
                title: Text(item.label),
                subtitle: item.detail == null ? null : Text(item.detail!),
                selected: answers.value[q.id]?.contains(item.label) ?? false,
                leading: Icon(
                  (answers.value[q.id]?.contains(item.label) ?? false)
                      ? Symbols.check_circle_rounded
                      : Symbols.circle_rounded,
                ),
                onTap: () async {
                  final selected = <String>{
                    if (q.multi) ...?answers.value[q.id],
                  };
                  if (!selected.add(item.label)) selected.remove(item.label);
                  if (!q.multi) free.value = {...free.value, q.id: ""};
                  answers.value = {...answers.value, q.id: selected.toList()};
                  if (quick) await submit();
                },
              ),
            if (q.other)
              TextFormField(
                key: ValueKey((
                  q.id,
                  q.multi ? null : answers.value[q.id]?.firstOrNull,
                )),
                initialValue: free.value[q.id],
                maxLength: 512,
                decoration: const InputDecoration(labelText: "Other…"),
                onChanged: (s) {
                  if (!q.multi && s.trim().isNotEmpty) {
                    answers.value = {...answers.value, q.id: []};
                  }
                  free.value = {...free.value, q.id: s};
                },
              ),
            if (!quick || (free.value[q.id]?.trim().isNotEmpty ?? false))
              FilledButton(
                onPressed: values(q).isEmpty
                    ? null
                    : quick
                    ? submit
                    : () => page.value++,
                child: Text(quick ? "Submit" : "Next"),
              ),
          ] else ...[
            for (final question in questions)
              ListTile(
                title: Text(question.heading),
                subtitle: Text(values(question).join(", ")),
                onTap: () => page.value = questions.indexOf(question),
              ),
            FilledButton(
              onPressed: questions.any((question) => values(question).isEmpty)
                  ? null
                  : submit,
              child: const Text("Submit"),
            ),
          ],
        ],
      );
    },
  );
}

typedef _Field = ({
  String key,
  String label,
  String type,
  bool required,
  List<String> options,
});

Widget? _form(AgentMap data, PieceSend send, PieceState state) {
  final Object? raw = data["fields"];
  if (raw is! List<Object?> || raw.isEmpty || raw.length > 16) return null;
  final fields = <_Field>[];
  final keys = <String>{};
  for (final Object? item in raw) {
    if (item is! AgentMap) return null;
    final String? id = _label(item["id"]);
    final String? label = _label(item["label"]);
    final Object? type = item["type"];
    if (id == null ||
        !keys.add(id) ||
        label == null ||
        type is! String ||
        !const {"text", "select", "toggle", "number", "date"}.contains(type)) {
      return null;
    }
    final options = <String>[];
    if (type == "select") {
      final Object? offered = item["options"];
      if (offered is! List<Object?> || offered.isEmpty || offered.length > 32) {
        return null;
      }
      for (final Object? option in offered) {
        final String? name = _label(option);
        if (name == null || options.contains(name)) return null;
        options.add(name);
      }
    }
    fields.add((
      key: id,
      label: label,
      type: type,
      required: item["required"] == true,
      options: options,
    ));
  }
  return HookBuilder(
    builder: (context) {
      final ValueNotifier<Map<String, Object>> values = useState(
        <String, Object>{
          for (final field in fields)
            if (field.type == "toggle") field.key: false,
          ...?(state.data["fields"] as AgentMap?)?.cast<String, Object>(),
        },
      );
      final ValueNotifier<String?> issue = useState<String?>(null);
      void set(_Field field, Object value) {
        values.value = {...values.value, field.key: value};
        state.set("fields", values.value);
        issue.value = null;
      }

      Future<void> submit() async {
        final result = <String, Object>{};
        final summary = <String>[];
        for (final field in fields) {
          Object? value = values.value[field.key];
          if (value == null || (value is String && value.trim().isEmpty)) {
            if (!field.required) continue;
            issue.value = "Complete ${field.label}.";
            return;
          }
          if (field.type == "number") {
            final num? n = num.tryParse(value.toString());
            if (n == null || !n.isFinite) {
              issue.value = "Enter a number for ${field.label}.";
              return;
            }
            value = n;
          }
          result[field.key] = value;
          summary.add("${field.label} = $value");
        }
        if (result.isEmpty) {
          issue.value = "Complete a field first.";
          return;
        }
        await send("submit", result, summary.join("\n"));
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          for (final field in fields)
            switch (field.type) {
              "toggle" => SwitchListTile(
                title: Text(field.label),
                value: values.value[field.key] == true,
                onChanged: (v) => set(field, v),
              ),
              "select" => DropdownButtonFormField<String>(
                initialValue: values.value[field.key] as String?,
                decoration: InputDecoration(labelText: field.label),
                isExpanded: true,
                items: [
                  for (final value in field.options)
                    DropdownMenuItem(
                      value: value,
                      child: Text(value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) set(field, value);
                },
              ),
              "date" => OutlinedButton.icon(
                icon: const Icon(Symbols.calendar_month_rounded),
                label: Text(
                  "${field.label} · ${values.value[field.key] ?? 'Choose date'}",
                ),
                onPressed: () async {
                  final DateTime? date = await showDatePicker(
                    context: context,
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2200, 12, 31),
                  );
                  if (date != null && context.mounted) {
                    set(field, date.toIso8601String().substring(0, 10));
                  }
                },
              ),
              _ => TextFormField(
                initialValue: values.value[field.key] as String?,
                decoration: InputDecoration(labelText: field.label),
                maxLength: 512,
                keyboardType: field.type == "number"
                    ? const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      )
                    : TextInputType.text,
                onChanged: (text) => set(field, text),
              ),
            },
          if (issue.value case final message?) Text(message),
          FilledButton(onPressed: submit, child: const Text("Submit")),
        ],
      );
    },
  );
}

Widget? _items(AgentMap data, PieceSend send, {required bool cards}) {
  final Object? items = data["items"];
  if (items is! List<Object?> || items.isEmpty || items.length > 32) {
    return null;
  }
  final children = <Widget>[];
  for (final Object? item in items) {
    if (item is! AgentMap) return null;
    final String? title = _label(item["title"]);
    final String? detail = _label(item["detail"]);
    if (title == null) return null;
    final Object? actions = item["actions"];
    final buttons = <Widget>[];
    if (actions != null) {
      if (actions is! List<Object?> || actions.length > 6) return null;
      for (final Object? action in actions) {
        if (action is! AgentMap) return null;
        final String? id = _label(action["id"]);
        final String? label = _label(action["label"]);
        final String? key = _label(item["id"]);
        if (id == null || key == null || label == null) return null;
        buttons.add(
          OutlinedButton(
            onPressed: () =>
                send("action", {"item": key, "action": id}, "$title · $label"),
            child: Text(label),
          ),
        );
      }
    }
    final tile = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(title),
          subtitle: detail == null ? null : Text(detail),
        ),
        if (buttons.isNotEmpty) Wrap(spacing: 6, children: buttons),
      ],
    );
    children.add(cards ? Card.filled(child: tile) : tile);
  }
  return Column(mainAxisSize: MainAxisSize.min, children: children);
}

Widget? _diagram(AgentMap data) {
  final Object? nodes = data["nodes"];
  final Object? edges = data["edges"];
  if (nodes is! List<Object?> ||
      nodes.isEmpty ||
      nodes.length > 32 ||
      edges is! List<Object?> ||
      edges.length > 48) {
    return null;
  }
  final names = <String, String>{};
  final unused = <String>{};
  for (final Object? node in nodes) {
    if (node is! AgentMap) return null;
    final String? id = _label(node["id"]);
    final String? label = _label(node["label"]);
    if (id == null || names.containsKey(id) || label == null) return null;
    names[id] = label;
    unused.add(id);
  }
  final rows = <Widget>[];
  Widget box(String label) => Card.filled(
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
  for (final Object? edge in edges) {
    if (edge is! AgentMap) return null;
    final String? from = names[edge["from"]];
    final String? to = names[edge["to"]];
    if (from == null || to == null) return null;
    unused.removeAll([edge["from"], edge["to"]]);
    rows.add(
      Row(
        children: [
          Expanded(child: box(from)),
          const Icon(Symbols.arrow_forward_rounded),
          Expanded(child: box(to)),
        ],
      ),
    );
  }
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [...rows, for (final id in unused) box(names[id]!)],
  );
}

Widget? galleryChart(AgentMap data) => _chart(data, miniature: true);

Widget? _chart(AgentMap data, {bool miniature = false}) {
  final Object? type = data["kind"];
  final Object? series = data["series"];
  final Object? rows = data["rows"];
  final String? x = _label(data["x"]);
  if (type is! String ||
      !const {"line", "bar", "area"}.contains(type) ||
      series is! List<Object?> ||
      series.isEmpty ||
      series.length > 6 ||
      rows is! List<Object?> ||
      rows.length < 2 ||
      rows.length > 256 ||
      x == null) {
    return null;
  }
  final labels = <String>[];
  final keys = <String>[];
  for (final Object? entry in series) {
    if (entry is! AgentMap) return null;
    final String? key = _label(entry["key"]);
    if (key == null || keys.contains(key)) return null;
    keys.add(key);
    labels.add(_label(entry["label"]) ?? key);
  }
  final values = <List<double>>[];
  final axis = <String>[];
  for (final Object? row in rows) {
    if (row is! AgentMap) return null;
    final String? tick = _label(row[x] is num ? "${row[x]}" : row[x]);
    if (tick == null) return null;
    axis.add(tick);
    final point = <double>[];
    for (final key in keys) {
      final Object? value = row[key];
      if (value is! num || !value.isFinite || value.abs() > 1e15) return null;
      point.add(value.toDouble());
    }
    values.add(point);
  }
  final String unit = _label(data["unit"]) ?? "";
  return HookBuilder(
    builder: (context) {
      final ValueNotifier<int> cursor = useState(values.length - 1);
      final ColorScheme cs = Theme.of(context).colorScheme;
      final List<Color> colors = [
        cs.primary,
        cs.tertiary,
        cs.secondary,
        cs.error,
        cs.onSurface,
        cs.outline,
      ];
      if (miniature) {
        return CustomPaint(painter: _Plot(type, values, colors, cursor.value));
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            axis[cursor.value],
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Wrap(
            spacing: 10,
            children: [
              for (var i = 0; i < labels.length; i++)
                Text(
                  "${labels[i]} ${values[cursor.value][i]}$unit",
                  style: TextStyle(color: colors[i]),
                ),
            ],
          ),
          SizedBox(
            height: 132,
            child: CustomPaint(
              painter: _Plot(type, values, colors, cursor.value),
            ),
          ),
          Slider(
            value: cursor.value.toDouble(),
            max: (values.length - 1).toDouble(),
            divisions: values.length - 1,
            semanticFormatterCallback: (v) => axis[v.round()],
            onChanged: (v) => cursor.value = v.round(),
          ),
        ],
      );
    },
  );
}

class _Plot extends CustomPainter {
  new(this.kind, this.rows, this.colors, this.cursor);
  final String kind;
  final List<List<double>> rows;
  final List<Color> colors;
  final int cursor;
  @override
  void paint(Canvas canvas, Size size) {
    double min = 0;
    double max = 0;
    for (final double v in rows.expand((r) => r)) {
      if (v < min) min = v;
      if (v > max) max = v;
    }
    if (max == min) max = min + 1;
    final double dx = size.width / rows.length;
    double x(int index) => dx * (index + .5);
    double y(double value) =>
        6 + (size.height - 12) * ((max - value) / (max - min));
    final guide = Paint()..color = colors.last.withValues(alpha: .5);
    canvas
      ..drawLine(Offset(0, y(0)), Offset(size.width, y(0)), guide)
      ..drawLine(Offset(x(cursor), 0), Offset(x(cursor), size.height), guide);
    for (var i = 0; i < rows.first.length; i++) {
      final paint = Paint()
        ..color = colors[i]
        ..strokeWidth = 2;
      final path = Path();
      for (var j = 0; j < rows.length; j++) {
        final double top = y(rows[j][i]);
        if (kind == "bar") {
          final double width = .8 * dx / rows.first.length;
          final double left = x(j) - .4 * dx + i * width;
          canvas.drawRect(
            Rect.fromPoints(Offset(left, top), Offset(left + width, y(0))),
            paint,
          );
        } else if (j == 0) {
          path.moveTo(x(j), top);
        } else {
          path.lineTo(x(j), top);
        }
      }
      if (kind == "bar") continue;
      canvas.drawPath(path, paint..style = PaintingStyle.stroke);
      if (kind == "area") {
        path
          ..lineTo(x(rows.length - 1), y(0))
          ..lineTo(x(0), y(0))
          ..close();
        canvas.drawPath(
          path,
          Paint()..color = colors[i].withValues(alpha: .15),
        );
      }
      canvas.drawCircle(
        Offset(x(cursor), y(rows[cursor][i])),
        4,
        paint..style = PaintingStyle.fill,
      );
    }
  }

  @override
  bool shouldRepaint(_Plot old) =>
      old.rows != rows ||
      old.cursor != cursor ||
      old.colors != colors ||
      old.kind != kind;
}
