import 'package:flutter/material.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Asks for a new profile's name. Null when cancelled.
Future<String?> showProfileNameDialog(BuildContext context) async {
  final controller = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final s = S.of(dialogContext);
      return AlertDialog(
        title: Text(s.addProfileLabel),
        content: Semantics(
          identifier: 'profile-name-field',
          child: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: s.profileNameLabel,
              hintText: s.profileNameHint,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.dialogCancelLabel),
          ),
          Semantics(
            identifier: 'profile-add-confirm',
            child: TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(s.addLabel),
            ),
          ),
        ],
      );
    },
  );
  return confirmed == true ? controller.text.trim() : null;
}
