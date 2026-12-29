import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';

import 'prototype/ble_prototype_page.dart';

class NoteList extends StatefulWidget {
  const NoteList({
    super.key,
    required this.notes,
    required this.selectedId,
    required this.onSelect,
    required this.onDelete,
    required this.onCreate,
  });

  final List<Note> notes;
  final String? selectedId;
  final ValueChanged<Note> onSelect;
  final ValueChanged<Note> onDelete;
  final VoidCallback onCreate;

  @override
  State<NoteList> createState() => _NoteListState();
}

class _NoteListState extends State<NoteList> {
  String _query = '';

  String _date(BuildContext context, DateTime utc) {
    final date = utc.toLocal();
    final format = MaterialLocalizations.of(context);
    return DateUtils.isSameDay(date, DateTime.now())
        ? format.formatTimeOfDay(
            TimeOfDay.fromDateTime(date),
            alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
          )
        : format.formatShortDate(date);
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final notes = widget.notes
        .where((note) => note.text.toLowerCase().contains(query))
        .toList();
    final theme = Theme.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Notes',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Bluetooth test',
                icon: const Icon(Icons.bluetooth),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const BlePrototypePage(),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'New note',
                icon: const Icon(Icons.edit_square),
                onPressed: widget.onCreate,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Search',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: notes.isEmpty
              ? Center(
                  child: Text(query.isEmpty ? 'No notes yet' : 'No matches'),
                )
              : ListView.separated(
                  itemCount: notes.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 16),
                  itemBuilder: (context, index) => _tile(context, notes[index]),
                ),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, Note note) {
    final colors = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey(note.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: colors.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.delete, color: colors.onError),
      ),
      onDismissed: (_) => widget.onDelete(note),
      child: ListTile(
        selected: note.id == widget.selectedId,
        selectedTileColor: colors.primaryContainer,
        selectedColor: colors.onPrimaryContainer,
        title: Text(
          note.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${_date(context, note.modifiedAt)}  '
          '${note.conflictCopy ? 'Conflict copy: ' : ''}${note.preview}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => widget.onSelect(note),
      ),
    );
  }
}
