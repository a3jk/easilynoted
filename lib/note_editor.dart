import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';

class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.note,
    required this.onChanged,
    required this.onDelete,
    this.onBack,
  });

  final Note note;
  final ValueChanged<String> onChanged;
  final VoidCallback onDelete;

  /// Null when the list is visible next to the editor.
  final VoidCallback? onBack;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late var _text = TextEditingController(text: widget.note.text);

  @override
  void didUpdateWidget(NoteEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.id != widget.note.id) {
      final previous = _text;
      _text = TextEditingController(text: widget.note.text);
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    } else if (widget.note.text != _text.text) {
      // Another device changed the open note. Keep the cursor where it was.
      final text = widget.note.text;
      final cursor = _text.selection.baseOffset.clamp(0, text.length);
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: cursor),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            if (widget.onBack != null)
              IconButton(
                tooltip: 'Back to notes',
                icon: const Icon(Icons.arrow_back_ios_new),
                onPressed: widget.onBack,
              ),
            const Spacer(),
            IconButton(
              tooltip: 'Delete note',
              icon: const Icon(Icons.delete_outline),
              onPressed: widget.onDelete,
            ),
          ],
        ),
      ),
      Expanded(
        child: TextField(
          // A new key per note resets focus, scroll position and undo history.
          key: ValueKey(widget.note.id),
          controller: _text,
          autofocus: widget.note.isBlank,
          expands: true,
          maxLines: null,
          textAlignVertical: TextAlignVertical.top,
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          style: Theme.of(context).textTheme.bodyLarge,
          decoration: const InputDecoration(
            hintText: 'Start writing',
            border: InputBorder.none,
            contentPadding: EdgeInsets.fromLTRB(20, 4, 20, 20),
          ),
          onChanged: widget.onChanged,
        ),
      ),
    ],
  );
}
