import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/mobile_mailbox_test.dart' as mailbox;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  mailbox.registerMobileMailboxTests([
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]);
}
