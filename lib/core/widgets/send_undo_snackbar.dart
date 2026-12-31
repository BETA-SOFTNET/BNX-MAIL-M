import 'package:flutter/material.dart';
import '../../models/attachment_model.dart';
import '../../models/email_model.dart';
import '../router/router.dart';
import 'email_body.dart';

/// Shows the 5-second "Message sent | Undo | View message" snackbar after sending.
void showSendUndoSnackBar({
  required ScaffoldMessengerState messenger,
  required EmailModel sentEmail,
  required String? sendId,
  required String? ownerEmail,
  required Future<Map<String, dynamic>?> Function(String sendId) onUndo,
  required void Function(Map<String, dynamic>? undoData) onRestoreCompose,
}) {
  messenger.hideCurrentSnackBar();
  final hasUndo = sendId != null && sendId.trim().isNotEmpty;

  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF18181B),
      elevation: 8,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      content: Row(
        children: [
          const Icon(
            Icons.check_box_outlined,
            color: Color(0xFF22C55E),
            size: 18,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Message sent',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (hasUndo) ...[
            TextButton(
              onPressed: () async {
                messenger.hideCurrentSnackBar();
                try {
                  final undoData = await onUndo(sendId);
                  onRestoreCompose(undoData);
                  messenger.showSnackBar(
                    const SnackBar(
                      duration: Duration(seconds: 2),
                      content: Text('Sending cancelled'),
                    ),
                  );
                } catch (_) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Could not cancel sending.'),
                    ),
                  );
                }
              },
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF60A5FA),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Undo',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
          TextButton(
            onPressed: () {
              messenger.hideCurrentSnackBar();
              goRouter.push(
                '/email/${Uri.encodeComponent(sentEmail.id)}',
                extra: EmailDetailNavigation(
                  folder: 'Sent',
                  messages: [
                    (
                      id: sentEmail.id,
                      ownerEmail: sentEmail.ownerEmail ?? ownerEmail,
                    ),
                  ],
                  index: 0,
                ).toExtra(),
              );
            },
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF60A5FA),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'View message',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: () => messenger.hideCurrentSnackBar(),
            borderRadius: BorderRadius.circular(12),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(
                Icons.close_rounded,
                color: Colors.white70,
                size: 17,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Parses attachments returned from `/api/mail/undo-send/:sendId`.
List<AttachmentModel> parseUndoAttachments(dynamic rawAttachments) {
  if (rawAttachments is! List) return const [];
  final result = <AttachmentModel>[];
  for (final item in rawAttachments) {
    if (item is Map<String, dynamic>) {
      result.add(AttachmentModel.fromJson(item));
    } else if (item is Map) {
      result.add(AttachmentModel.fromJson(Map<String, dynamic>.from(item)));
    }
  }
  return result;
}
