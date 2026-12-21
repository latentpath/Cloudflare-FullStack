import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import 'todo_repository.dart';

enum _TodoAction { edit, delete }

class TodoListItem extends StatelessWidget {
  const TodoListItem({
    super.key,
    required this.todo,
    required this.busy,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final Todo todo;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Card(
      child: CheckboxListTile(
        key: ValueKey('todo-completed-${todo.id}'),
        value: todo.completed,
        onChanged: busy ? null : (value) => onToggle(value ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        title: InkWell(
          onTap: onEdit,
          child: Text(
            todo.title,
            style: todo.completed
                ? const TextStyle(decoration: TextDecoration.lineThrough)
                : null,
          ),
        ),
        subtitle: todo.description.isEmpty ? null : Text(todo.description),
        secondary: PopupMenuButton<_TodoAction>(
          key: ValueKey('todo-actions-${todo.id}'),
          tooltip: l.todoActions,
          onSelected: (action) {
            switch (action) {
              case _TodoAction.edit:
                onEdit();
              case _TodoAction.delete:
                onDelete();
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(value: _TodoAction.edit, child: Text(l.todoEdit)),
            PopupMenuItem(value: _TodoAction.delete, child: Text(l.todoDelete)),
          ],
        ),
      ),
    );
  }
}
