import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:bit_tool_module/bit_tool_module.dart';

class _MockResponse {
  final String body;
  final int statusCode;
  const _MockResponse(this.body, this.statusCode);
}

class _MockDioAdapter implements HttpClientAdapter {
  final Future<_MockResponse> Function(RequestOptions options) handler;
  _MockDioAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final res = await handler(options);
    return ResponseBody.fromString(
      res.body,
      res.statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BitToolModule API & Architecture Tests', () {
    test('BitToolApiModule initializes with all 8 modules', () {
      final module = BitToolApiModule(
        tokenProvider: () async => 'test-bearer-token',
      );

      expect(module.contacts, isNotNull);
      expect(module.notes, isNotNull);
      expect(module.calendar, isNotNull);
      expect(module.calculator, isNotNull);
      expect(module.notifications, isNotNull);
      expect(module.weather, isNotNull);
      expect(module.currency, isNotNull);
      expect(module.userProfile, isNotNull);
    });

    test('All Bit Tool API services send Bearer token, correct URIs, and parse payloads', () async {
      final recordedRequests = <({String method, String url, String? auth, dynamic body})>[];

      final mockDio = Dio(BaseOptions(validateStatus: (_) => true))
        ..httpClientAdapter = _MockDioAdapter((options) async {
          final decodedBody = options.data;
          recordedRequests.add((
            method: options.method,
            url: options.uri.toString(),
            auth: options.headers['Authorization']?.toString(),
            body: decodedBody,
          ));

          final path = options.uri.path;
          final method = options.method;

        // 1. User Profile (/api/users/me)
        if (path == '/api/users/me' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 28,
                'email': 'ravinew2004@bnxmail.com',
                'fullName': 'Ravi Kumar',
                'accountType': 'BUSINESS',
              },
            }),
            200,
          );
        }

        // 2. Calculator Standard + Compare endpoints
        if (path == '/api/calculator/history' && method == 'GET') {
          return _MockResponse(jsonEncode({'success': true, 'data': []}), 200);
        }
        if (path == '/api/calculator/history/all' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'sess_901',
                  'title': 'Calculated Log',
                  'totalAmount': 15554.0,
                  'itemCount': 1,
                  'items': [
                    {
                      'id': 'item_1',
                      'sequence': 1,
                      'value': 15554.0,
                      'operator': '=',
                      'runningTotal': 15554.0,
                      'label': 'Total',
                    }
                  ],
                }
              ],
            }),
            200,
          );
        }
        if (path == '/api/calculator/sessions' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'sess_902', 'title': 'Calculated Log'},
            }),
            201,
          );
        }
        if (path == '/api/calculator/sessions/sess_902/items' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'item_101',
                'sessionId': 'sess_902',
                'sequence': 1,
                'value': 10000.0,
                'operator': '=',
                'runningTotal': 10000.0,
              },
            }),
            201,
          );
        }
        if (path == '/api/calculator/sessions/sess_902' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'sess_902', 'title': 'Calculated Log', 'items': []},
            }),
            200,
          );
        }
        if (path == '/api/calculator/sessions/sess_902' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calculator/compare/history' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {'id': 'cmp_1', 'title': 'Vendor Quote', 'mode': 'compare', 'items': []},
              ],
            }),
            200,
          );
        }
        if (path == '/api/calculator/compare/sessions' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'cmp_2', 'title': 'Comparison Log', 'mode': 'compare'},
            }),
            201,
          );
        }
        if (path == '/api/calculator/compare/sessions/cmp_2/items' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'citem_1',
                'sessionId': 'cmp_2',
                'description': 'Paper A4',
                'valueA': 250.0,
                'valueB': 230.0,
              },
            }),
            201,
          );
        }
        if (path == '/api/calculator/compare/sessions/cmp_2/items/citem_1' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'citem_1',
                'description': 'Paper A4',
                'valueA': 250.0,
                'valueB': 220.0,
              },
            }),
            200,
          );
        }
        if (path == '/api/calculator/compare/sessions/cmp_2/items/citem_1' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calculator/compare/sessions/cmp_2' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calculator/compare/history' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calculator/sessions' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }

        // 3. Calendar endpoints
        if (path == '/api/calendar/categories' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [{'id': 'cat_1', 'name': 'Audit', 'color': '#EF4444'}],
            }),
            200,
          );
        }
        if (path == '/api/calendar/categories' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'cat_2', 'name': 'Tax', 'color': '#10B981'},
            }),
            201,
          );
        }
        if (path == '/api/calendar/events/month' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'evt_1',
                  'title': 'GST Filing',
                  'startTime': '2026-12-10T09:00:00.000',
                  'endTime': '2026-12-10T10:00:00.000',
                  'categoryId': 'general',
                }
              ],
            }),
            200,
          );
        }
        if (path == '/api/calendar/events' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'evt_2',
                'title': 'Vendor Call',
                'startTime': '2026-12-03T09:00:00.000',
                'endTime': '2026-12-03T10:00:00.000',
                'categoryId': 'general',
              },
            }),
            201,
          );
        }
        if (path == '/api/calendar/events/evt_2' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'evt_2',
                'title': 'Updated Vendor Call',
                'startTime': '2026-12-03T09:00:00.000',
                'endTime': '2026-12-03T10:00:00.000',
                'categoryId': 'general',
              },
            }),
            200,
          );
        }
        if (path == '/api/calendar/events/evt_2' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calendar/reminders' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {'id': 'rem_1', 'title': 'Pay Bill', 'date': '2026-12-03', 'time': '10:00 AM', 'isCompleted': false}
              ],
            }),
            200,
          );
        }
        if (path == '/api/calendar/reminders' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'rem_2', 'title': 'Follow up', 'date': '2026-12-03', 'time': '10:00 AM'},
            }),
            201,
          );
        }
        if (path == '/api/calendar/reminders/rem_2' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'rem_2', 'title': 'Updated Follow up', 'date': '2026-12-03', 'time': '11:00 AM'},
            }),
            200,
          );
        }
        if (path == '/api/calendar/reminders/rem_2/complete' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'rem_2', 'title': 'Updated Follow up', 'date': '2026-12-03', 'isCompleted': true},
            }),
            200,
          );
        }
        if (path == '/api/calendar/reminders/rem_2' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calendar/notes' && method == 'GET') {
          return _MockResponse(jsonEncode({'success': true, 'data': []}), 200);
        }
        if (path == '/api/calendar/notes' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'dn_1', 'title': 'Memo', 'date': '2026-12-03', 'content': 'Text'},
            }),
            201,
          );
        }
        if (path == '/api/calendar/notes/dn_1' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'dn_1', 'title': 'Memo 2', 'date': '2026-12-03', 'content': 'Text 2'},
            }),
            200,
          );
        }
        if (path == '/api/calendar/notes/dn_1' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/calendar/search' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'events': [], 'reminders': [], 'notes': []},
            }),
            200,
          );
        }

        // 4. Contacts endpoints
        if (path == '/api/contacts/get-all' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'count': 1,
              'data': [
                {'id': 'cnt_1', 'firstName': 'Kamesh', 'lastName': 'R', 'email': 'kamesh@bnxmail.com'}
              ],
            }),
            200,
          );
        }
        if (path == '/api/contacts/get' && method == 'GET') {
          return _MockResponse(jsonEncode({'success': true, 'count': 1, 'data': []}), 200);
        }
        if (path == '/api/contacts/get/cnt_1' && method == 'GET') {
          return _MockResponse(
            jsonEncode({'success': true, 'data': {'id': 'cnt_1', 'firstName': 'Kamesh'}}),
            200,
          );
        }
        if (path == '/api/contacts/add' && method == 'POST') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'cnt_2', 'firstName': 'Vikram', 'lastName': 'Sharma', 'email': 'vikram@cliks.com'},
            }),
            201,
          );
        }
        if (path == '/api/contacts/update/cnt_2' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': {'id': 'cnt_2', 'firstName': 'Vikram', 'role': 'CFO'},
            }),
            200,
          );
        }
        if (path == '/api/contacts/delete/cnt_2' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }

        // 5. Notes endpoints
        if (path == '/api/notes' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {'id': 'note_1', 'title': 'Tax Audit', 'content': 'GSTR-9', 'isPinned': true}
              ],
            }),
            200,
          );
        }
        if (path == '/api/notes/note_1' && method == 'GET') {
          return _MockResponse(
            jsonEncode({'success': true, 'data': {'id': 'note_1', 'title': 'Tax Audit', 'content': 'GSTR-9'}}),
            200,
          );
        }
        if (path == '/api/notes/create' && method == 'POST') {
          return _MockResponse(
            jsonEncode({'success': true, 'data': {'id': 'note_2', 'title': 'Rent', 'content': 'Rs 45k'}}),
            201,
          );
        }
        if (path == '/api/notes/update/note_2' && method == 'PUT') {
          return _MockResponse(
            jsonEncode({'success': true, 'data': {'id': 'note_2', 'title': 'Rent Paid', 'content': 'NEFT'}}),
            200,
          );
        }
        if (path == '/api/notes/delete/note_2' && method == 'DELETE') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }

        // 6. Notifications endpoints
        if (path == '/api/notifications' && method == 'GET') {
          return _MockResponse(
            jsonEncode({
              'success': true,
              'data': [
                {'id': 'notif_1', 'title': 'Tax Due', 'message': 'GSTR-3B due', 'isRead': false}
              ],
            }),
            200,
          );
        }
        if (path == '/api/notifications/notif_1/read' && method == 'PUT') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/notifications/read-all' && method == 'PUT') {
          return _MockResponse(jsonEncode({'success': true}), 200);
        }

        // 7. Weather & Reverse Geocode public endpoints
        if (options.uri.host == 'api.open-meteo.com') {
          return _MockResponse(
            jsonEncode({
              'latitude': 13.125,
              'longitude': 79.875,
              'current': {'temperature_2m': 30.8, 'is_day': 1, 'weathercode': 2, 'relative_humidity_2m': 66, 'wind_speed_10m': 8.4},
              'hourly': {'time': ['2026-12-03T00:00'], 'temperature_2m': [25.4]},
              'daily': {'time': ['2026-12-03'], 'weathercode': [2], 'temperature_2m_max': [31.5], 'temperature_2m_min': [23.1]},
            }),
            200,
          );
        }
        if (options.uri.host == 'api.bigdatacloud.net') {
          return _MockResponse(
            jsonEncode({'city': 'Tiruvallur', 'principalSubdivision': 'Tamil Nadu', 'countryName': 'India'}),
            200,
          );
        }

        // 8. Currency public endpoints (real Frankfurter v2 JSON list format)
        if (options.uri.host == 'api.frankfurter.dev' && path == '/v2/currencies') {
          return _MockResponse(
            jsonEncode([
              {'iso_code': 'USD', 'name': 'US Dollar', 'symbol': r'$'},
              {'iso_code': 'INR', 'name': 'Indian Rupee', 'symbol': '₹'},
            ]),
            200,
          );
        }
        if (options.uri.host == 'api.frankfurter.dev' && path == '/v2/rates') {
          return _MockResponse(
            jsonEncode([
              {'date': '2026-12-03', 'base': 'USD', 'quote': 'INR', 'rate': 92.75},
            ]),
            200,
          );
        }

        return _MockResponse(jsonEncode({'message': 'Unhandled route: $method $path'}), 404);
      });

      final module = BitToolApiModule(
        customDio: mockDio,
        tokenProvider: () async => 'jwt-token-xyz',
      );

      // Verify all 8 modules end-to-end
      final profile = await module.userProfile.getCurrentUser();
      expect(profile.email, 'ravinew2004@bnxmail.com');

      final calcHist = await module.calculator.getHistory();
      expect(calcHist.length, 1); // verified automatic fallback to /history/all
      expect(calcHist.first.id, 'sess_901');
      final sess = await module.calculator.createSession(title: 'Calculated Log', applicationName: 'Cliks Business');
      await module.calculator.addSessionItem(sessionId: sess.id, sequence: 1, value: 10000, operator: '=', runningTotal: 10000);
      await module.calculator.getSessionById(sess.id);
      await module.calculator.deleteSession(sess.id);
      final cmpHist = await module.calculator.getCompareHistory();
      expect(cmpHist.first.id, 'cmp_1');
      final cmpSess = await module.calculator.createCompareSession(title: 'Comparison Log');
      final cmpItem = await module.calculator.addCompareItem(sessionId: cmpSess.id, description: 'Paper A4', valueA: 250, valueB: 230);
      await module.calculator.updateCompareItem(sessionId: cmpSess.id, itemId: cmpItem.id, valueB: 220);
      await module.calculator.deleteCompareItem(sessionId: cmpSess.id, itemId: cmpItem.id);
      await module.calculator.deleteCompareSession(cmpSess.id);
      await module.calculator.clearCompareHistory();
      await module.calculator.clearAllSessions();

      expect((await module.calendar.getCategories()).first.name, 'Audit');
      await module.calendar.createCategory(name: 'Tax', color: '#10B981');
      expect((await module.calendar.getMonthEvents(year: 2026, month: 12)).first.title, 'GST Filing');
      final ev = await module.calendar.createEvent(title: 'Vendor Call', startTime: DateTime(2026, 12, 3, 9), endTime: DateTime(2026, 12, 3, 10), categoryId: 'general');
      await module.calendar.updateEvent(ev.id, title: 'Updated Vendor Call');
      await module.calendar.deleteEvent(ev.id);
      expect((await module.calendar.getReminders('2026-12-03')).first.title, 'Pay Bill');
      final rem = await module.calendar.createReminder(title: 'Follow up', date: '2026-12-03', time: '10:00 AM');
      await module.calendar.updateReminder(rem.id, title: 'Updated Follow up');
      expect((await module.calendar.completeReminder(rem.id)).isCompleted, isTrue);
      await module.calendar.deleteReminder(rem.id);
      await module.calendar.getDateNotes('2026-12-03');
      final dn = await module.calendar.createDateNote(title: 'Memo', date: '2026-12-03', content: 'Text');
      await module.calendar.updateDateNote(dn.id, title: 'Memo 2');
      await module.calendar.deleteDateNote(dn.id);
      await module.calendar.searchCalendar('GST');

      expect((await module.contacts.getAllContacts()).first.email, 'kamesh@bnxmail.com');
      await module.contacts.getPaginatedContacts(page: 1, limit: 20, search: 'Kamesh');
      await module.contacts.getContactById('cnt_1');
      final cnt = await module.contacts.createContact(firstName: 'Vikram', lastName: 'Sharma', email: 'vikram@cliks.com');
      expect((await module.contacts.updateContact(cnt.id, role: 'CFO')).role, 'CFO');
      await module.contacts.deleteContact(cnt.id);

      expect((await module.notes.getNotes(allApps: true)).first.title, 'Tax Audit');
      await module.notes.getNoteById('note_1');
      final note = await module.notes.createNote(title: 'Rent', content: 'Rs 45k');
      expect((await module.notes.updateNote(note.id, title: 'Rent Paid')).title, 'Rent Paid');
      await module.notes.deleteNote(note.id);

      expect((await module.notifications.getNotifications()).first.id, 'notif_1');
      expect(await module.notifications.markOneAsRead('notif_1'), isTrue);
      expect(await module.notifications.markAllAsRead(), isTrue);

      final weather = await module.weather.fetchForecast(latitude: 13.1439, longitude: 79.9079, city: 'Tiruvallur', country: 'Tamil Nadu');
      expect(weather?.current.temperature, 30.8);
      final geo = await module.weather.reverseGeocode(latitude: 13.1439, longitude: 79.9079);
      expect(geo['city'], 'Tiruvallur');

      final currencies = await module.currency.getCurrencies();
      expect(currencies.any((c) => c.code == 'INR'), isTrue);
      final rate = await module.currency.getExchangeRate(from: 'USD', to: 'INR');
      expect(rate?.rate, 92.75);

      // Verify Bearer header attached on authenticated APIs
      final authedCalls = recordedRequests.where(
        (r) => r.url.contains('api.bit-tool.com') || r.url.contains('api.bnxmail.com'),
      );
      expect(authedCalls.isNotEmpty, isTrue);
      for (final req in authedCalls) {
        expect(req.auth, 'Bearer jwt-token-xyz');
      }
    });

    test('Contacts provider manages contacts and search query', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final state = container.read(bitToolContactsProvider);
      expect(state.contacts, isA<List<ContactModel>>());

      final added = await container.read(bitToolContactsProvider.notifier).addContact(
        firstName: 'Ananya',
        lastName: 'Iyer',
        email: 'ananya@bittool.dev',
        phone: '+91 9988776655',
        company: 'BitTool Inc',
        role: 'Tech Lead',
      );
      expect(added, isTrue);

      final updatedState = container.read(bitToolContactsProvider);
      expect(updatedState.contacts.any((c) => c.firstName == 'Ananya'), isTrue);

      container.read(bitToolContactsProvider.notifier).setSearchQuery('Ananya');
      expect(container.read(bitToolContactsProvider).filteredContacts.length, 1);
    });

    test('Notes provider creates, pins, and deletes notes', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initialNotes = container.read(bitToolNotesProvider);
      expect(initialNotes.notes, isA<List<NoteModel>>());

      final created = await container.read(bitToolNotesProvider.notifier).createNote(
        title: 'Standup Notes',
        content: 'Review deployment checklists',
        color: '#FED7D7',
        isPinned: true,
      );
      expect(created, isTrue);

      final updatedState = container.read(bitToolNotesProvider);
      final newNote = updatedState.notes.firstWhere((n) => n.title == 'Standup Notes');
      expect(newNote.isPinned, isTrue);

      final deleted = await container.read(bitToolNotesProvider.notifier).deleteNote(newNote.id);
      expect(deleted, isTrue);
    });

    test('Calculator provider manages tape state and sessions', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final calcState = container.read(bitToolCalculatorProvider);
      expect(calcState.sessions, isA<List<CalculatorSession>>());
    });
  });

  group('BitToolRightUtilityRail UI Tests', () {
    testWidgets('Renders rail and toggles panels correctly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.centerRight,
                child: BitToolRightUtilityRail(),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify the rail is present with exact tools from web rail design
      expect(find.byType(BitToolRightUtilityRail), findsOneWidget);
      expect(find.byTooltip('Beta Apps'), findsOneWidget);
      expect(find.byTooltip('Calculator'), findsOneWidget);
      expect(find.byTooltip('Calendar'), findsOneWidget);
      expect(find.byTooltip('Notes'), findsOneWidget);
      expect(find.byTooltip('Contacts'), findsOneWidget);
      expect(find.byTooltip('Keyboard'), findsOneWidget);
      expect(find.byTooltip('Customize Pins'), findsOneWidget);
      expect(find.byTooltip('Quick Note'), findsOneWidget);
      expect(find.byTooltip('Toggle Drawer'), findsOneWidget);

      // Verify obsolete popup menu button is GONE
      expect(find.byTooltip('More Utilities'), findsNothing);

      // Initially only the slim icon rail is open (side panel is collapsed)
      expect(find.text('BETA'), findsNothing);
      expect(find.text('CALCULATOR'), findsNothing);

      await tester.tap(find.byTooltip('Customize Pins'));
      await tester.pumpAndSettle();
      expect(find.text('EDIT\nPINS'), findsOneWidget);
      await tester.tap(find.byTooltip('Finish Editing Pins'));
      await tester.pumpAndSettle();
      expect(find.text('EDIT\nPINS'), findsNothing);

      // 1. Open Calculator (history should be collapsed initially)
      await tester.tap(find.byTooltip('Calculator'));
      await tester.pumpAndSettle();
      expect(find.text('CALCULATOR'), findsOneWidget);
      expect(find.text('TAPE ARCHIVES'), findsNothing);

      // Tapping History opens TAPE ARCHIVES
      await tester.tap(find.byTooltip('History'));
      await tester.pumpAndSettle();
      expect(find.text('TAPE ARCHIVES'), findsOneWidget);

      // 2. Open Calendar
      await tester.tap(find.byTooltip('Calendar'));
      await tester.pumpAndSettle();
      expect(find.text('CALENDAR'), findsOneWidget);

      // 3. Open Notes
      await tester.tap(find.byTooltip('Notes'));
      await tester.pumpAndSettle();
      expect(find.text('NOTES'), findsOneWidget);

      // 4. Open Contacts
      await tester.tap(find.byTooltip('Contacts'));
      await tester.pumpAndSettle();
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Global Contacts'), findsOneWidget);

      // 5. Open Keyboard
      await tester.tap(find.byTooltip('Keyboard'));
      await tester.pumpAndSettle();
      expect(find.text('KEYBOARD'), findsOneWidget);
    });

    testWidgets('Desktop OS renders contact form inside Bit Tool right panel',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Row(
                  children: const [
                    Expanded(child: SizedBox()),
                    BitToolRightUtilityRail(),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Contacts panel
        await tester.tap(find.byTooltip('Contacts'));
        await tester.pumpAndSettle();
        expect(find.text('Connections'), findsOneWidget);
        expect(find.text('Global Contacts'), findsOneWidget);

        // Tap '+' (Add Contact) button
        await tester.tap(find.byTooltip('Add Contact'));
        await tester.pumpAndSettle();

        // Verify form is rendered inside panel (Full Name *, Email Address *, Phone, Role, Save Contact)
        expect(find.text('Full Name *'), findsOneWidget);
        expect(find.text('Email Address *'), findsOneWidget);
        expect(find.text('Phone'), findsOneWidget);
        expect(find.text('Role'), findsOneWidget);
        expect(find.text('Save Contact'), findsOneWidget);

        // Close form via 'x'
        await tester.tap(find.byIcon(LucideIcons.x).last);
        await tester.pumpAndSettle();
        expect(find.text('Full Name *'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
