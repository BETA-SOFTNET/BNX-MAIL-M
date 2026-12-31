import 'package:flutter/material.dart';

/// Shared confirmation dialogs for Trash Restore and Permanent Delete actions
/// so desktop and mobile behave consistently before calling existing APIs.
Future<bool> confirmRestoreEmails(
  BuildContext context, {
  int count = 1,
}) async {
  final isMultiple = count > 1;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: Color(0xFFDCFCE7),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.restore_rounded,
              color: Color(0xFF16A34A),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isMultiple ? 'Restore $count emails?' : 'Restore email?',
            ),
          ),
        ],
      ),
      content: Text(
        isMultiple
            ? 'These $count emails will be restored from Trash back to your Inbox.'
            : 'This email will be restored from Trash back to your Inbox.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF16A34A),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          icon: const Icon(Icons.restore_rounded, size: 18),
          label: const Text('Restore'),
        ),
      ],
    ),
  );
  return result == true;
}

Future<bool> confirmPermanentDeleteEmails(
  BuildContext context, {
  int count = 1,
}) async {
  final isMultiple = count > 1;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: Color(0xFFFEE2E2),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.delete_forever_rounded,
              color: Color(0xFFDC2626),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isMultiple
                  ? 'Delete $count emails permanently?'
                  : 'Delete permanently?',
            ),
          ),
        ],
      ),
      content: Text(
        isMultiple
            ? 'These $count emails will be permanently removed. This action cannot be undone.'
            : 'This email will be permanently removed. This action cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          icon: const Icon(Icons.delete_forever_rounded, size: 18),
          label: const Text('Delete forever'),
        ),
      ],
    ),
  );
  return result == true;
}

/// Shared confirmation dialog before discarding a compose or inline reply/forward draft.
Future<bool> confirmDiscardDraft(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: Color(0xFFFEE2E2),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.delete_outline_rounded,
              color: Color(0xFFDC2626),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(child: Text('Discard this email?')),
        ],
      ),
      content: const Text(
        'This draft will be discarded and unsaved changes will be lost.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Discard'),
        ),
      ],
    ),
  );
  return result == true;
}
