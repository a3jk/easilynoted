import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';

import 'note_editor.dart';
import 'note_list.dart';
import 'notes_controller.dart';
import 'sync/devices_page.dart';
import 'sync/sync_service.dart';

/// Shows list and editor side by side on wide windows, and one at a time on
/// phones and narrow windows.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller, required this.sync});

  final NotesController controller;
  final SyncService sync;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _wideLayout = 700.0;

  final _editorKey = GlobalKey();
  String? _selectedId;

  NotesController get _controller => widget.controller;

  void _select(String? id) {
    final previous = _selectedId;
    if (id == previous) return;
    setState(() => _selectedId = id);
    if (previous != null) _controller.finishEditing(previous);
  }

  void _showDevices() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => DevicesPage(sync: widget.sync)),
  );

  void _createNote() => _select(_controller.create().id);

  void _delete(Note note) {
    if (note.id == _selectedId) setState(() => _selectedId = null);
    _controller.delete(note.id);
    if (note.isBlank) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Note deleted'),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _controller.restore(note),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyN, control: true):
          _createNote,
    },
    child: Focus(
      autofocus: true,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) =>
              _buildLayout(context, constraints.maxWidth >= _wideLayout),
        ),
      ),
    ),
  );

  Widget _buildLayout(BuildContext context, bool wide) {
    var selected = _selectedId == null ? null : _controller[_selectedId!];
    // It may have been deleted on another device.
    if (selected != null && selected.deleted) selected = null;
    final open = selected;
    final list = NoteList(
      notes: _controller.notes,
      selectedId: wide ? _selectedId : null,
      onSelect: (note) => _select(note.id),
      onDelete: _delete,
      onCreate: _createNote,
      onShowDevices: _showDevices,
    );
    final editor = open == null
        ? null
        : NoteEditor(
            key: _editorKey,
            note: open,
            onChanged: (text) => _controller.edit(open.id, text),
            onDelete: () => _delete(open),
            onBack: wide ? null : () => _select(null),
          );

    final Widget content;
    if (wide) {
      content = Row(
        children: [
          SizedBox(width: 300, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: editor ?? const Center(child: Text('No note selected')),
          ),
        ],
      );
    } else {
      content = editor ?? list;
    }

    return PopScope(
      canPop: wide || open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(null);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              if (_controller.saveError != null)
                MaterialBanner(
                  content: const Text(
                    "Your latest changes couldn't be saved on this device.",
                  ),
                  actions: [
                    TextButton(
                      onPressed: _controller.flush,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
  }
}
